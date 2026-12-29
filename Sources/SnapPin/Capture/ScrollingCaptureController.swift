import Foundation
import AppKit
import SwiftUI
import ScreenCaptureKit
import CoreGraphics
import CoreMedia
import CoreVideo
import SnapPinCore

/// 调整时遮罩处理选区，锁定后滚轮穿透到目标应用。控制面板始终独立交互。
@MainActor
final class ScrollingCaptureController {
    static let shared = ScrollingCaptureController()

    private var overlayWindow: ScrollOverlayWindow?
    private var overlayView: ScrollDimMaskView?
    private var controlWindow: ScrollSessionPanel?
    private var panelWasMoved = false
    private var stream: SCStream?
    private var streamOutput: ScrollStreamOutput?
    private var stitchTimer: Timer?

    private var initialCapture: DisplayCapture?
    private var isAdjusting = true
    private var isAutoScrolling = false
    private var isStitching = false
    private var pacing = ScrollCapturePacing()
    private var needsLiveAnchor = false

    private var targetScreenFrame: CGRect = .zero
    private var targetLocalRect: CGRect = .zero

    private var stitchedImage: CGImage?
    private var frameCount: Int = 0
    private let panelState = ScrollControlPanelState()

    private var latestFrameBox = LatestFrameBox()

    private var privateSession = false
    private var lastFrame: CGImage?
    private var awaitingFirstFrameSince: TimeInterval?

    private init() {}

    var isActive: Bool { overlayWindow != nil }

    func start() {
        guard !isActive else { return }
        guard PermissionService.shared.ensureScreenRecordingPermissionForCapture() else { return }

        ToastHUD.shared.show(L10n.t("Select a region to capture while scrolling", zh: "请框选需要滚动截长图的区域（支持智能吸附）"), symbol: "arrow.down.doc", accent: .systemCyan, duration: 2.2)

        CaptureCoordinator.shared.startCapture(mode: .regionPicker { [weak self] displayCapture, localRect in
            self?.beginSession(displayCapture: displayCapture, localRect: localRect)
        })
    }

    func beginSession(displayCapture: DisplayCapture, localRect: CGRect) {
        stopAndCleanup()

        privateSession = CapturePrivacy.enabled
        initialCapture = displayCapture
        targetScreenFrame = displayCapture.screenFrame
        targetLocalRect = localRect
        isAdjusting = true
        isAutoScrolling = false
        frameCount = 1
        pacing = ScrollCapturePacing()
        latestFrameBox.clear()

        guard updateInitialCropFromRect(localRect) else {
            ToastHUD.shared.show(L10n.t("The selection is too small for scrolling capture", zh: "选区过小，无法开始滚动长截图"), symbol: "exclamationmark.triangle.fill", accent: .systemOrange)
            return
        }

        showDimOverlayWindow(screenFrame: displayCapture.screenFrame, initialLocalRect: localRect)
        showControlPanel()
        updateControlUI()
    }

    @discardableResult
    private func updateInitialCropFromRect(_ localRect: CGRect) -> Bool {
        guard let capture = initialCapture else { return false }
        let pixelRect = CoordinateConverter.viewLocalToImagePixelRect(
            localRect: localRect,
            scaleFactor: capture.scaleFactor,
            imagePixelWidth: capture.cgImage.width,
            imagePixelHeight: capture.cgImage.height
        )
        guard pixelRect.width >= 16, pixelRect.height >= 40,
              let crop = capture.cgImage.cropping(to: pixelRect)
        else { return false }
        stitchedImage = crop
        return true
    }

    private func lockRegionAndStartCapture(autoScroll: Bool) {
        guard isAdjusting, let capture = initialCapture else { return }
        guard updateInitialCropFromRect(targetLocalRect), let initialImg = stitchedImage else {
            ToastHUD.shared.show(L10n.t("Make the selection larger", zh: "选区过小，请先拉大选区"), symbol: "exclamationmark.triangle.fill", accent: .systemOrange)
            return
        }

        isAdjusting = false
        frameCount = 1
        pacing = ScrollCapturePacing()
        latestFrameBox.clear()

        needsLiveAnchor = autoScroll
        lastFrame = initialImg
        overlayView?.isAdjusting = false
        overlayView?.needsDisplay = true
        overlayWindow?.ignoresMouseEvents = true
        controlWindow?.makeKeyAndOrderFront(nil)

        startSampling(capture: capture, viewport: initialImg)
        if autoScroll { startAutoScrollInternal() }
        updateControlUI()
    }

    private func startSampling(capture: DisplayCapture, viewport: CGImage) {
        startHardwareStream(displayID: capture.displayID, localRect: targetLocalRect,
                            pixelWidth: viewport.width, pixelHeight: viewport.height)
        stitchTimer?.invalidate()
        stitchTimer = Timer.scheduledTimer(withTimeInterval: ScrollCapturePacing.tick, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.performStitchTick() }
        }
    }

    private func resumeIfReady() {
        guard panelState.isReady, let capture = initialCapture, let lastFrame else { return }
        panelState.isReady = false
        overlayWindow?.orderFront(nil)
        controlWindow?.makeKeyAndOrderFront(nil)
        // Compare the live viewport with the existing seam before sending another event.
        needsLiveAnchor = false
        startSampling(capture: capture, viewport: lastFrame)
    }

    private func showResult() {
        stopSampling()
        isAutoScrolling = false
        panelState.isReady = true
        panelState.showSeam = false
        overlayWindow?.orderOut(nil)
        updateControlUI()
    }

    private func startHardwareStream(displayID: CGDirectDisplayID, localRect: CGRect, pixelWidth: Int, pixelHeight: Int) {
        let excludedIDs = Set([overlayWindow?.windowNumber, controlWindow?.windowNumber].compactMap { $0 })
        let frameBox = latestFrameBox

        Task { [weak self] in
            guard let self else { return }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else { throw CocoaError(.fileNoSuchFile) }
                let excluded = content.windows.filter { excludedIDs.contains(Int($0.windowID)) }
                let filter = SCContentFilter(display: scDisplay, excludingWindows: excluded)

                let config = SCStreamConfiguration()
                config.sourceRect = localRect
                config.width = max(pixelWidth, 16)
                config.height = max(pixelHeight, 16)
                config.scalesToFit = false
                config.captureResolution = .best
                config.showsCursor = false
                config.minimumFrameInterval = CMTime(value: 1, timescale: ScrollCapturePacing.streamFPS)
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.queueDepth = 3

                let output = ScrollStreamOutput { cgImage in
                    frameBox.set(cgImage)
                }
                let scStream = SCStream(filter: filter, configuration: config, delegate: nil)
                let q = DispatchQueue(label: "com.snappin.scroll.stream", qos: .userInitiated)
                try scStream.addStreamOutput(output, type: .screen, sampleHandlerQueue: q)
                try await scStream.startCapture()

                guard self.latestFrameBox === frameBox else {
                    try? await scStream.stopCapture()
                    return
                }
                self.streamOutput = output
                self.awaitingFirstFrameSince = ProcessInfo.processInfo.systemUptime
                self.stream = scStream
            } catch {
                guard self.latestFrameBox === frameBox else { return }
                self.pause(L10n.t("Could not start capture. Select the region again.", zh: "采集启动失败，请重新框选。"))
                ToastHUD.shared.show(L10n.t("Could not start scrolling capture. \(error.localizedDescription)", zh: "滚动采集流启动失败：\(error.localizedDescription)"), symbol: "exclamationmark.triangle.fill", accent: .systemOrange)
            }
        }
    }

    private func showDimOverlayWindow(screenFrame: CGRect, initialLocalRect: CGRect) {
        let panel = ScrollOverlayWindow(
            contentRect: screenFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating + 1
        panel.hidesOnDeactivate = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.onEscape = { [weak self] in self?.cancelSession() }
        panel.onEnter = { [weak self] in self?.finishCopy() }

        let view = ScrollDimMaskView(
            frame: NSRect(origin: .zero, size: screenFrame.size),
            selectionRect: initialLocalRect,
            onRectChanged: { [weak self] newLocalRect in
                guard let self, self.isAdjusting else { return }
                self.targetLocalRect = newLocalRect
                if self.updateInitialCropFromRect(newLocalRect) {
                    self.updateControlUI()
                }
                if !self.panelWasMoved { self.resetPanelPosition() }
            },
            onScrollWheelStart: { [weak self] in
                guard let self, self.isAdjusting else { return }
                self.lockRegionAndStartCapture(autoScroll: false)
            }
        )
        panel.contentView = view
        panel.makeKeyAndOrderFront(nil)
        overlayView = view
        overlayWindow = panel
    }

    private var globalRegion: CGRect {
        CoordinateConverter.viewLocalToAppKitGlobal(localRect: targetLocalRect, screenAppKitFrame: targetScreenFrame)
    }

    private var defaultPanelFrame: CGRect {
        ScrollPanelLayout.placement(beside: globalRegion, visible: initialCapture?.screen.visibleFrame ?? targetScreenFrame)
    }

    private func resetPanelPosition() {
        panelWasMoved = false
        controlWindow?.setFrameOrigin(defaultPanelFrame.origin)
    }

    private func movePanel(by delta: CGSize) {
        guard let panel = controlWindow else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? panel.screen
        let next = panel.frame.offsetBy(dx: delta.width, dy: delta.height)
        let bounds = screen?.visibleFrame ?? targetScreenFrame
        panel.setFrameOrigin(CoordinateConverter.clampRect(next, inside: bounds).origin)
        panelWasMoved = true
    }

    private func showControlPanel() {
        let hosting = NSHostingController(rootView: ScrollControlHUDView(
            state: panelState,
            onMove: { [weak self] in self?.movePanel(by: $0) },
            onReset: { [weak self] in self?.resetPanelPosition() },
            onManualScroll: { [weak self] in
                guard let self else { return }
                if self.isAdjusting { self.lockRegionAndStartCapture(autoScroll: false) }
                else {
                    self.resumeIfReady()
                    self.panelState.warning = nil
                    self.pacing.resume()
                }
            },
            onToggleAutoScroll: { [weak self] in self?.toggleAutoScroll() },
            refresh: { [weak self] in self?.updateControlUI() },
            onEdit: { [weak self] in self?.finishEdit() },
            onCopy: { [weak self] in self?.finishCopy() },
            onPin: { [weak self] in self?.finishPin() },
            onBeautify: { [weak self] in self?.finishBeautify() },
            onSave: { [weak self] in self?.finishSave() },
            onCancel: { [weak self] in self?.cancelSession() }
        ))

        let panel = ScrollSessionPanel(
            contentRect: defaultPanelFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.configureControls()
        panel.minSize = ScrollPanelLayout.size
        panel.maxSize = ScrollPanelLayout.size
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hosting.sizingOptions = []
        hosting.view.frame = CGRect(origin: .zero, size: ScrollPanelLayout.size)
        panel.contentViewController = hosting
        panel.setFrame(defaultPanelFrame, display: false)
        panel.onEnter = { [weak self] in self?.finishCopy() }
        panel.onEscape = { [weak self] in self?.cancelSession() }
        controlWindow = panel
        panel.makeKeyAndOrderFront(nil)
    }

    private func pause(_ reason: String) {
        isAutoScrolling = false
        panelState.warning = reason
        updateControlUI()
    }

    private func performStitchTick() {
        guard !isAdjusting, !isStitching, !panelState.isReady, panelState.warning == nil,
              let currentBase = stitchedImage else { return }
        if isAutoScrolling, let panel = controlWindow,
           panel.frame.insetBy(dx: -12, dy: -12).contains(NSEvent.mouseLocation) {
            isAutoScrolling = false
            updateControlUI()
        }
        guard stream != nil else { return }
        let nextFrame: CGImage
        switch latestFrameBox.takeLatest(settle: isAutoScrolling) {
        case .settling: return
        case .empty:
            if let since = awaitingFirstFrameSince {
                if ProcessInfo.processInfo.systemUptime - since >= 2.2 {
                    pause(L10n.t("No initial frame. Select the region again.", zh: "未收到首帧，请重新框选。"))
                }
            } else {
                handleProgress(.noFrame)
            }
            return
        case .ready(let frame):
            awaitingFirstFrameSince = nil
            nextFrame = frame
        }
        // The frozen picker and live stream can differ in cursor, focus and color.
        // Auto mode hasn't moved yet, so anchor directly to the first live frame.
        if needsLiveAnchor {
            needsLiveAnchor = false
            lastFrame = nextFrame
            stitchedImage = nextFrame
            updateControlUI()
            handleProgress(.unchanged)
            return
        }
        isStitching = true
        let box = latestFrameBox, old = lastFrame, direction = panelState.direction
        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                ImageStitcher.stitch(base: currentBase, nextFrame: nextFrame, previous: old, direction: direction)
            }.value
            guard let self, self.latestFrameBox === box else { return }
            self.isStitching = false
            switch outcome {
            case .joined(let result):
                self.stitchedImage = result.image
                self.lastFrame = nextFrame
                self.frameCount += 1
                self.pacing.adjustStep(addedPixels: result.addedPixels, viewportHeight: nextFrame.height)
                self.handleProgress(.joined)
                self.panelState.seamY = result.seamY
                self.updateControlUI()
            case .unchanged:
                self.handleProgress(.unchanged)
            case .unmatched:
                self.handleProgress(.unmatched)
            case .invalidSize:
                self.pause(L10n.t("The capture size changed. Save the current result and select a new region.", zh: "画面尺寸变化，请保存已有部分并重新框选。"))
            case .limit:
                self.pause(L10n.t("Capture limits reached. Save the current result and continue in sections.", zh: "已达 24,000 像素或面积上限，请分段保存。"))
            case .renderFailed:
                self.pause(L10n.t("Image processing failed. The previous result is available while you retry.", zh: "图像处理失败，已保留上次结果，可重试。"))
            }
        }
    }

    private func handleProgress(_ input: ScrollCapturePacing.Input) {
        switch pacing.observe(input, automatic: isAutoScrolling) {
        case .wait: break
        case .scroll: sendSyntheticScroll()
        case .ready: showResult()
        case .checkRegion:
            pause(L10n.t("No movement. Check the region or try scrolling manually.", zh: "未检测到滚动，请检查选区或尝试手动滚动。"))
        case .checkOverlap:
            pause(L10n.t("Scroll back until some of the preview is visible, then resume manually.", zh: "暂时无法对齐，已保留长图。请回滚到能看到部分预览内容的位置，再点手动续接。"))
        }
    }

    private func autoScrollPoint() -> CGPoint? {
        guard let panel = controlWindow,
              let point = ScrollPanelLayout.scrollPoint(in: globalRegion, avoiding: panel.frame) else {
            pause(L10n.t("Move the panel off the region, then resume.", zh: "请拖动标题栏移开面板，再继续滚动。"))
            return nil
        }
        let primaryH = NSScreen.screens.first?.frame.height ?? targetScreenFrame.height
        return CGPoint(x: point.x, y: primaryH - point.y)
    }

    private func sendSyntheticScroll() {
        let mouseAppKit = NSEvent.mouseLocation
        if let ctrlFrame = controlWindow?.frame, ctrlFrame.insetBy(dx: -12, dy: -12).contains(mouseAppKit) {
            isAutoScrolling = false
            updateControlUI()
            return
        }

        guard let quartzPt = autoScrollPoint() else { return }
        if let scrollEvt = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: (panelState.direction == .up ? 1 : -1) * pacing.stepPoints(height: targetLocalRect.height), wheel2: 0, wheel3: 0) {
            scrollEvt.location = quartzPt
            scrollEvt.post(tap: .cghidEventTap)
        }
    }

    private func updateControlUI() {
        guard let img = stitchedImage else { return }
        panelState.isAdjusting = isAdjusting
        panelState.isAutoScrolling = isAutoScrolling
        panelState.frameCount = frameCount
        panelState.pixelSizeText = "\(img.width) × \(img.height) px"
        let isSeam = panelState.showSeam && panelState.seamY != nil
        let preview: CGImage
        if isSeam, let seam = panelState.seamY {
            let half = min(min(seam, img.height - seam), max(20, img.width / 4))
            preview = img.cropping(to: CGRect(x: 0, y: seam - half, width: img.width, height: 2 * half)) ?? img
        } else { preview = img }
        panelState.previewImage = NSImage(cgImage: preview, size: NSSize(width: preview.width, height: preview.height))
    }

    private func toggleAutoScroll() {
        if isAdjusting {
            if !AXIsProcessTrusted() {
                promptAccessibilityForAutoScroll()
                return
            }
            lockRegionAndStartCapture(autoScroll: true)
            return
        }

        if !isAutoScrolling && !AXIsProcessTrusted() {
            promptAccessibilityForAutoScroll()
            return
        }
        if isAutoScrolling {
            isAutoScrolling = false
            updateControlUI()
        } else {
            startAutoScrollInternal()
            updateControlUI()
        }
    }

    private func startAutoScrollInternal() {
        resumeIfReady()
        panelState.warning = nil
        isAutoScrolling = true
        pacing.resume()
        guard let quartzPt = autoScrollPoint() else { return }
        CGWarpMouseCursorPosition(quartzPt)
        // The timer processes queued frames before the next wheel event.
    }

    private func promptAccessibilityForAutoScroll() {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.t("Automatic Scrolling Requires Accessibility", zh: "「自动滚动」需要辅助功能权限")
        alert.informativeText = L10n.t("Grant Accessibility access for automatic scrolling, or use your mouse or trackpad to scroll manually.", zh: "发送自动滚轮事件需要系统「辅助功能」权限；你现在也可以直接点「手动滚动」用鼠标/触控板手动滚动（无需权限）。")
        alert.addButton(withTitle: L10n.t("Open Accessibility Settings", zh: "去开启辅助功能"))
        alert.addButton(withTitle: L10n.t("Scroll Manually", zh: "改为手动滚动"))
        alert.addButton(withTitle: L10n.t("Cancel", zh: "取消")).keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            PermissionService.shared.requestAccessibilityPermission()
            PermissionService.shared.openAccessibilitySettings()
        } else if response == .alertSecondButtonReturn && isAdjusting {
            lockRegionAndStartCapture(autoScroll: false)
        }
    }

    private func finishEdit() {
        guard let img = stitchedImage else { return }
        if privateSession { CapturePrivacy.mark(img) }
        stopAndCleanup()
        ProjectEditor.show(img)
    }

    private func finishCopy() {
        guard let img = stitchedImage else { stopAndCleanup(); return }
        if privateSession { CapturePrivacy.mark(img) }
        stopAndCleanup()
        CaptureCoordinator.copyImageToPasteboard(img)
        let recorded = HistoryManager.shared.record(cgImage: img, source: .screenshot)
        SoundFeedback.play(.copy)
        if AppSettings.shared.showQuickAccessOverlay {
            let fileURL = recorded.map { HistoryManager.shared.imageURL(for: $0) }
            QuickAccessOverlayController.shared.present(cgImage: img, existingFileURL: fileURL, historyItemID: recorded?.id)
        } else {
            ToastHUD.shared.show(L10n.t("Copied scrolling capture (\(img.width) × \(img.height))", zh: "长截图已复制（\(img.width) × \(img.height)）"))
        }
    }

    private func finishPin() {
        guard let img = stitchedImage else { stopAndCleanup(); return }
        if privateSession { CapturePrivacy.mark(img) }
        stopAndCleanup()
        let recorded = HistoryManager.shared.record(cgImage: img, source: .pin)
        PinManager.shared.pin(cgImage: img, historyItemID: recorded?.id)
        SoundFeedback.play(.pin)
    }

    private func finishBeautify() {
        guard let img = stitchedImage else { stopAndCleanup(); return }
        if privateSession { CapturePrivacy.mark(img) }
        stopAndCleanup()
        HistoryManager.shared.record(cgImage: img, source: .screenshot)
        BeautifyWindowController.shared.present(cgImage: img)
    }

    private func finishSave() {
        guard let img = stitchedImage else { stopAndCleanup(); return }
        if privateSession { CapturePrivacy.mark(img) }
        // Keep the full image until the save really succeeds. A cancelled export is recoverable.
        if isAdjusting { overlayWindow?.orderOut(nil) } else { showResult() }
        controlWindow?.orderOut(nil)
        if CaptureCoordinator.presentSavePanel(for: img) {
            stopAndCleanup()
            HistoryManager.shared.record(cgImage: img, source: .screenshot)
        } else {
            if isAdjusting { overlayWindow?.orderFront(nil) }
            controlWindow?.makeKeyAndOrderFront(nil)
        }
    }

    private func cancelSession() {
        stopAndCleanup()
    }

    private func stopSampling() {
        stitchTimer?.invalidate()
        stitchTimer = nil
        let activeStream = stream
        stream = nil
        streamOutput = nil
        if let activeStream {
            Task { try? await activeStream.stopCapture() }
        }
        isStitching = false
        latestFrameBox = LatestFrameBox()
        awaitingFirstFrameSince = nil
    }

    private func stopAndCleanup() {
        stopSampling()
        isAdjusting = true
        isAutoScrolling = false
        initialCapture = nil
        lastFrame = nil
        panelState.isReady = false
        panelState.warning = nil
        panelState.seamY = nil
        panelState.previewImage = nil
        panelState.direction = .down
        panelState.showSeam = false
        latestFrameBox.clear()
        overlayWindow?.orderOut(nil)
        overlayWindow?.close()
        overlayWindow = nil
        overlayView = nil
        controlWindow?.orderOut(nil)
        controlWindow?.close()
        controlWindow = nil
        panelWasMoved = false
        stitchedImage = nil
    }
}

@MainActor
private final class ScrollControlPanelState: ObservableObject {
    @Published var isReady = false
    @Published var isAdjusting: Bool = true
    @Published var isAutoScrolling: Bool = false
    @Published var frameCount: Int = 1
    @Published var pixelSizeText: String = ""
    @Published var warning: String?
    @Published var direction = ImageStitcher.Direction.down
    @Published var seamY: Int?
    @Published var showSeam = false
    @Published var previewImage: NSImage?
}

private struct ScrollControlHUDView: View {
    @ObservedObject var state: ScrollControlPanelState
    let onMove: (CGSize) -> Void
    let onReset: () -> Void
    let onManualScroll: () -> Void
    let onToggleAutoScroll: () -> Void
    let refresh: () -> Void
    let onEdit: () -> Void
    let onCopy: () -> Void
    let onPin: () -> Void
    let onBeautify: () -> Void
    let onSave: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            // 顶部标题条
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SnapPinTheme.hudCyan)
                Text(state.isReady ? L10n.t("Capture ready", zh: "长图已就绪") : L10n.t("Scrolling Capture", zh: "滚动长截图"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 0)
                Text(state.isAdjusting ? L10n.t("Adjust Region", zh: "调整范围") : L10n.t("\(state.frameCount) frames", zh: "已拼 \(state.frameCount) 帧"))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        (state.isAdjusting ? SnapPinTheme.hudCyan : SnapPinTheme.success).opacity(0.22),
                        in: Capsule()
                    )
                    .foregroundStyle(state.isAdjusting ? SnapPinTheme.hudCyan : SnapPinTheme.success)

                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 20, height: 20)
                        .background(Color.white.opacity(0.1), in: Circle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("Cancel (Esc)", zh: "取消 (Esc)"))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(height: 24)
            .overlay {
                ScrollPanelGrip(onMove: onMove, onReset: onReset)
                    .padding(.trailing, 26)
                    .help(L10n.t("Drag to move · Double-click to reset", zh: "拖动标题栏移动面板，双击复位"))
            }

            // 实时长图预览区
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.black.opacity(0.45))
                if let img = state.previewImage {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .padding(4)
                }
                Text(state.pixelSizeText)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.88))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.68), in: Capsule())
                    .padding(5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            .frame(height: 132)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.12), lineWidth: 1))

            HStack {
                Picker(L10n.t("Direction", zh: "方向"), selection: $state.direction) {
                    Text(L10n.t("Down", zh: "向下")).tag(ImageStitcher.Direction.down)
                    Text(L10n.t("Up", zh: "向上")).tag(ImageStitcher.Direction.up)
                }.labelsHidden().pickerStyle(.segmented).disabled(!state.isAdjusting)
                Button(state.showSeam ? L10n.t("Show Full Image", zh: "查看全图") : L10n.t("Show Seams", zh: "查看接缝")) {
                    state.showSeam.toggle()
                    refresh()
                }.disabled(state.seamY == nil)
            }
            Text(state.warning ?? (state.isReady
                 ? L10n.t("Edit, save or copy the image. Resume if more content loads.", zh: "可直接编辑、保存或复制。若页面还有内容，可继续滚动。")
                 : state.isAdjusting
                 ? L10n.t("Choose a direction and scroll inside the region, or start automatically.", zh: "选择方向后，在亮区滚动或点下方开始。")
                 : (state.isAutoScrolling ? L10n.t("Auto-scrolling · Hover over this panel to pause", zh: "自动滚动中 · 鼠标移入本面板自动暂停") : L10n.t("Scroll slowly inside the region in the selected direction.", zh: "请按所选方向在亮区内缓慢滚动。"))))
                .font(.system(size: 11))
                .foregroundStyle(state.warning != nil ? Color.orange : state.isReady ? SnapPinTheme.success : Color.white.opacity(0.8))
                .lineLimit(3)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)

            // 主操作区（清晰主次按钮）
            HStack(spacing: 6) {
                if state.isAdjusting || state.warning != nil || state.isReady {
                    Button(action: onManualScroll) {
                        Label(state.isAdjusting ? L10n.t("Scroll Manually", zh: "手动滚动") : L10n.t("Resume Manually", zh: "手动续接"), systemImage: "hand.draw")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }

                Button(action: onToggleAutoScroll) {
                    Label(
                        state.isAutoScrolling ? L10n.t("Pause Scrolling", zh: "暂停滚动") : state.isReady ? L10n.t("Resume", zh: "继续滚动") : L10n.t("Auto-Scroll", zh: "自动滚动"),
                        systemImage: state.isAutoScrolling ? "pause.fill" : "arrow.down.circle.fill"
                    )
                    .font(.system(size: 12, weight: .semibold))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(state.isAutoScrolling ? .orange : state.isReady ? .gray : SnapPinTheme.accent)
                .controlSize(.regular)
            }

            Divider().overlay(Color.white.opacity(0.12))

            HStack(spacing: 5) {
                Button(action: onEdit) {
                    Text(L10n.t("Edit", zh: "编辑"))
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(SnapPinTheme.accent, in: RoundedRectangle(cornerRadius: 6))
                }
                Button(action: onSave) {
                    Text(L10n.t("Save", zh: "保存"))
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(SnapPinTheme.success, in: RoundedRectangle(cornerRadius: 6))
                }
                Button(action: onCopy) {
                    Text(L10n.t("Copy", zh: "复制"))
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
                }
                Button(action: onPin) {
                    Image(systemName: "pin.fill").frame(width: 26, height: 28)
                        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                }
                .help(L10n.t("Pin on Screen", zh: "贴图置顶"))
                Button(action: onBeautify) {
                    Image(systemName: "sparkles").frame(width: 26, height: 28)
                        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                }
                .help(L10n.t("Screenshot Studio", zh: "美化套壳"))
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .buttonStyle(.plain)
            .lineLimit(1)
        }
        .padding(12)
        .frame(width: ScrollPanelLayout.size.width, height: ScrollPanelLayout.size.height)
        .background(
            ScrollHUDVisualEffect()
                .overlay(SnapPinTheme.hudBackdropOverlay)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(SnapPinTheme.hudBorder, lineWidth: 1))
        .preferredColorScheme(.dark)
    }
}

private struct ScrollHUDVisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

private struct ScrollPanelGrip: NSViewRepresentable {
    let onMove: (CGSize) -> Void
    let onReset: () -> Void

    func makeNSView(context: Context) -> ScrollGripView { ScrollGripView() }
    func updateNSView(_ view: ScrollGripView, context: Context) {
        view.onMove = onMove
        view.onReset = onReset
    }
}

final class ScrollGripView: NSView {
    var onMove: ((CGSize) -> Void)?
    var onReset: (() -> Void)?
    private var lastPoint: CGPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            lastPoint = nil
            onReset?()
        } else {
            lastPoint = window?.convertPoint(toScreen: event.locationInWindow)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let previous = lastPoint, let window else { return }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        lastPoint = point
        onMove?(CGSize(width: point.x - previous.x, height: point.y - previous.y))
    }

    override func mouseUp(with event: NSEvent) { lastPoint = nil }
}

class ScrollSessionPanel: EscapePanel {
    func configureControls() {
        // AppKit resets the level to .floating when isFloatingPanel is set.
        isFloatingPanel = true
        hidesOnDeactivate = false
        hasShadow = true
        ignoresMouseEvents = false
        isMovableByWindowBackground = false
        level = .statusBar + 2
    }

    var onEnter: (() -> Void)?

    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            onEnter?()
        } else {
            super.keyDown(with: event)
        }
    }
}

private final class ScrollOverlayWindow: ScrollSessionPanel {
    override var canBecomeKey: Bool { !ignoresMouseEvents }
}

/// 全屏暗色遮罩 + 亮色镂空 + 可拖拽缩放选区视图（flipped 坐标系，与 CaptureCanvasView 完全一致）
private final class ScrollDimMaskView: NSView {
    override var isFlipped: Bool { true }

    var isAdjusting: Bool = true
    private var selectionRect: CGRect
    private let onRectChanged: (CGRect) -> Void
    private let onScrollWheelStart: () -> Void

    private enum DragMode {
        case none
        case moving(lastPoint: CGPoint)
        case resizing(handle: ResizeHandle)
    }
    private var dragMode: DragMode = .none

    init(
        frame: NSRect,
        selectionRect: CGRect,
        onRectChanged: @escaping (CGRect) -> Void,
        onScrollWheelStart: @escaping () -> Void
    ) {
        self.selectionRect = selectionRect
        self.onRectChanged = onRectChanged
        self.onScrollWheelStart = onScrollWheelStart
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        ctx.saveGState()
        let dimPath = CGMutablePath()
        dimPath.addRect(bounds)
        dimPath.addRect(selectionRect)
        ctx.addPath(dimPath)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.50).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.setStrokeColor(NSColor.systemCyan.cgColor)
        ctx.setLineWidth(isAdjusting ? 2.0 : 2.5)
        if !isAdjusting {
            ctx.setLineDash(phase: 0, lengths: [8, 5])
        }
        ctx.stroke(selectionRect)
        ctx.restoreGState()

        if isAdjusting {
            let handleSize: CGFloat = 8
            for handle in ResizeHandle.allCases {
                let pt = handle.center(in: selectionRect)
                let hr = CGRect(x: pt.x - handleSize / 2, y: pt.y - handleSize / 2, width: handleSize, height: handleSize)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fillEllipse(in: hr)
                ctx.setStrokeColor(NSColor.systemCyan.cgColor)
                ctx.setLineWidth(1.5)
                ctx.strokeEllipse(in: hr)
            }

            let tip = L10n.t("Drag the edges to adjust the region. Scroll or use the buttons to start.", zh: "拖动边框调整选区 · 在亮区滚动或点面板按钮开始")
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
            let ts = (tip as NSString).size(withAttributes: attrs)
            let pillW = ts.width + 20
            let pillH: CGFloat = 24
            let pillX = min(max(selectionRect.midX - pillW / 2, 12), bounds.width - pillW - 12)
            let pillY = selectionRect.minY >= pillH + 12 ? (selectionRect.minY - pillH - 8) : (selectionRect.minY + 10)
            let pillRect = CGRect(x: pillX, y: pillY, width: pillW, height: pillH)

            ctx.saveGState()
            let path = CGPath(roundedRect: pillRect, cornerWidth: 12, cornerHeight: 12, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(NSColor(calibratedRed: 0.08, green: 0.11, blue: 0.16, alpha: 0.88).cgColor)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(NSColor.systemCyan.withAlphaComponent(0.7).cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
            ctx.restoreGState()

            (tip as NSString).draw(at: CGPoint(x: pillRect.minX + 10, y: pillRect.minY + 4.5), withAttributes: attrs)
        }
    }

    private func hitTestHandle(at pt: CGPoint, tolerance: CGFloat = 11) -> ResizeHandle? {
        for handle in ResizeHandle.allCases {
            let c = handle.center(in: selectionRect)
            if hypot(pt.x - c.x, pt.y - c.y) <= tolerance {
                return handle
            }
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        guard isAdjusting else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if let handle = hitTestHandle(at: pt) {
            dragMode = .resizing(handle: handle)
        } else if selectionRect.contains(pt) {
            dragMode = .moving(lastPoint: pt)
        } else {
            dragMode = .none
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isAdjusting else { return }
        let rawPt = convert(event.locationInWindow, from: nil)
        let pt = CGPoint(
            x: min(max(rawPt.x, bounds.minX), bounds.maxX),
            y: min(max(rawPt.y, bounds.minY), bounds.maxY)
        )
        switch dragMode {
        case .moving(let last):
            let dx = pt.x - last.x
            let dy = pt.y - last.y
            let moved = selectionRect.offsetBy(dx: dx, dy: dy)
            selectionRect = CoordinateConverter.clampRect(moved, inside: bounds)
            dragMode = .moving(lastPoint: pt)
            needsDisplay = true
            onRectChanged(selectionRect)

        case .resizing(let handle):
            var next = handle.resizedRect(from: selectionRect, to: pt, bounds: bounds)
            if next.width < 40 { next.size.width = 40 }
            if next.height < 40 { next.size.height = 40 }
            next = CoordinateConverter.clampRect(next, inside: bounds)
            selectionRect = next
            needsDisplay = true
            onRectChanged(selectionRect)

        case .none:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        dragMode = .none
    }

    override func scrollWheel(with event: NSEvent) {
        guard isAdjusting else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if selectionRect.contains(pt) {
            onScrollWheelStart()
        }
    }
}

private final class LatestFrameBox: @unchecked Sendable {
    private let lock = NSLock()
    private var frame: CGImage?
    private var firstArrival: TimeInterval = 0
    private var lastArrival: TimeInterval = 0
    enum Sample { case empty, settling, ready(CGImage) }

    func set(_ img: CGImage) {
        lock.lock()
        lastArrival = ProcessInfo.processInfo.systemUptime
        if frame == nil { firstArrival = lastArrival }
        frame = img
        lock.unlock()
    }

    func takeLatest(settle: Bool) -> Sample {
        lock.lock()
        defer { lock.unlock() }
        guard let f = frame else { return .empty }
        let now = ProcessInfo.processInfo.systemUptime
        // Allow a quiet frame interval while bounding the delay on animated pages.
        if settle && now - lastArrival < ScrollCapturePacing.quietPeriod && now - firstArrival < ScrollCapturePacing.maxSettle { return .settling }
        frame = nil
        return .ready(f)
    }

    func clear() {
        lock.lock()
        frame = nil
        lock.unlock()
    }
}

private final class ScrollStreamOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let onFrame: @Sendable (CGImage) -> Void

    init(onFrame: @escaping @Sendable (CGImage) -> Void) {
        self.onFrame = onFrame
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              CMSampleBufferIsValid(sampleBuffer),
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = attachments.first?[.status] as? Int,
              SCFrameStatus(rawValue: status) == .complete,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer)
        else { return }
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cg = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return }
        onFrame(cg)
    }
}
