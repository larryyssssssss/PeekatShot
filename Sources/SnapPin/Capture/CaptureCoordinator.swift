import Foundation
import AppKit
import SnapPinCore

/// 截屏完成后的意图动作
enum CaptureCompletionAction {
    case copy(CGImage)
    case pin(CGImage, globalFrame: CGRect)
    case save(CGImage)
    case ocr(CGImage)
    case translate(CGImage, anchorGlobalFrame: CGRect)
    case askAI(CGImage)
    case qrCode(CGImage)
    case beautify(CGImage)
    case scrollCapture(capture: DisplayCapture, localRect: CGRect)
    case recordRegion(capture: DisplayCapture, localRect: CGRect)
    case copyColor(String)
    case selectedRegion(capture: DisplayCapture, localRect: CGRect)
    case cancel
}

enum CaptureMode {
    case standard
    case directOCR
    case regionPicker(onPicked: @MainActor (DisplayCapture, CGRect) -> Void)
}

/// 协调多显示器截屏会话的全生命周期
@MainActor
final class CaptureCoordinator {
    static let shared = CaptureCoordinator()

    private var overlayWindows: [CaptureOverlayWindow] = []
    private var isCapturing = false
    private var isStarting = false
    private var regionPickerCallback: (@MainActor (DisplayCapture, CGRect) -> Void)?

    private init() {}

    var isActive: Bool { isCapturing || isStarting }

    func startCapture(mode: CaptureMode = .standard) {
        guard !isActive else { return }
        guard PermissionService.shared.ensureScreenRecordingPermissionForCapture() else { return }

        isStarting = true
        if case .regionPicker(let cb) = mode {
            regionPickerCallback = cb
        } else {
            regionPickerCallback = nil
        }

        // 排除临时浮层，保留贴图及其他主体窗口。
        var excludedTransientWindows = Set(QuickAccessOverlayController.shared.activeWindowNumbers)
        excludedTransientWindows.formUnion(PinManager.shared.visibleActionsWindowNumbers)
        if let historyWindow = HistoryWindowController.shared.visibleWindowNumber {
            excludedTransientWindows.insert(historyWindow)
        }
        if let toastNum = ToastHUD.shared.activeWindowNumber {
            excludedTransientWindows.insert(toastNum)
        }

        // 1. 截屏前快照底层窗口层级与 PID（仅排除上述临时浮层，不排除 SnapPin 主体窗口）
        let privateCapture = CapturePrivacy.enabled
        let detector = WindowDetector(excludingWindowNumbers: excludedTransientWindows)
        let includeCursor = AppSettings.shared.includeCursorInCapture

        Task { [weak self] in
            guard let self else { return }
            do {
                let captures = try await ScreenCaptureService.captureAllDisplays(
                    includeCursor: includeCursor,
                    excludedWindowNumbers: excludedTransientWindows
                )
                if privateCapture { captures.forEach { CapturePrivacy.mark($0.cgImage) } }
                self.presentOverlays(captures: captures, detector: detector, mode: mode)
            } catch {
                self.isStarting = false
                SoundFeedback.play(.error)
                ToastHUD.shared.show(error.localizedDescription, symbol: "exclamationmark.triangle.fill", accent: .systemOrange, duration: 2.6)
            }
        }
    }

    func cancelCapture() {
        closeAllOverlays()
    }

    private func presentOverlays(captures: [DisplayCapture], detector: WindowDetector, mode: CaptureMode) {
        closeAllOverlays()
        isStarting = false
        isCapturing = true

        let mouseLocation = NSEvent.mouseLocation
        var primaryWindow: CaptureOverlayWindow?

        for capture in captures {
            let win = CaptureOverlayWindow(
                capture: capture,
                detector: detector,
                mode: mode,
                onActivateScreen: { [weak self] activeWin in
                    self?.clearSelectionOnOtherWindows(except: activeWin)
                },
                onComplete: { [weak self, displayID = capture.displayID] action in
                    self?.handleCompletion(action, displayID: displayID)
                }
            )
            win.canvasView.onQuickOCR = { [weak self] image in
                self?.closeAllOverlays()
                Self.quickOCR(image)
            }
            overlayWindows.append(win)
            win.orderFrontRegardless()
            if capture.screenFrame.contains(mouseLocation) {
                primaryWindow = win
                win.canvasView.beginHover(atScreenPoint: mouseLocation)
            }
        }

        NSApp.activate(ignoringOtherApps: true)
        (primaryWindow ?? overlayWindows.first)?.makeKeyAndOrderFront(nil)
    }

    private func clearSelectionOnOtherWindows(except activeWindow: CaptureOverlayWindow) {
        for win in overlayWindows where win !== activeWindow {
            win.canvasView.resetToIdleHover()
        }
        activeWindow.makeKey()
    }

    private func closeAllOverlays() {
        for win in overlayWindows {
            win.canvasView.endTextEditing(commit: false)
            win.orderOut(nil)
            win.close()
        }
        overlayWindows.removeAll()
        isCapturing = false
        isStarting = false
        NSCursor.arrow.set()
    }

    private func handleCompletion(_ action: CaptureCompletionAction, displayID: CGDirectDisplayID) {
        let appInfo: SourceAppInfo?
        switch action {
        case .copy, .pin, .save, .beautify, .translate, .askAI, .ocr:
            appInfo = overlayWindows.first { $0.canvasView.capture.displayID == displayID }?.canvasView.selectionSourceApp
        default:
            appInfo = nil
        }
        closeAllOverlays()

        @discardableResult
        func record(_ image: CGImage, source: HistoryItem.SourceKind) -> HistoryItem? {
            HistoryManager.shared.record(
                cgImage: image, source: source,
                sourceAppName: appInfo?.name, sourceAppBundleID: appInfo?.bundleID
            )
        }

        switch action {
        case .cancel:
            break

        case .copyColor(let colorText):
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(colorText, forType: .string)
            SoundFeedback.play(.copy)
            ToastHUD.shared.show(L10n.t("Copied color \(colorText)", zh: "已复制色值 \(colorText)"), symbol: "eyedropper.halffull", accent: .systemCyan)

        case .copy(let cgImage):
            Self.copyImageToPasteboard(cgImage)
            let recorded = record(cgImage, source: .screenshot)
            SoundFeedback.play(.copy)
            // 开启左下角 5 秒快捷卡片时不再重复弹底部 Toast，避免双提示打架；直接复用刚保存的文件，零重复编码
            if AppSettings.shared.showQuickAccessOverlay {
                let fileURL = recorded.map { HistoryManager.shared.imageURL(for: $0) }
                QuickAccessOverlayController.shared.present(cgImage: cgImage, existingFileURL: fileURL, historyItemID: recorded?.id)
            } else {
                ToastHUD.shared.show(L10n.t("Copied image (\(cgImage.width) × \(cgImage.height))", zh: "已复制到剪贴板（\(cgImage.width) × \(cgImage.height)）"))
            }

        case .pin(let cgImage, let globalFrame):
            let recorded = record(cgImage, source: .pin)
            PinManager.shared.pin(cgImage: cgImage, at: globalFrame, historyItemID: recorded?.id)
            SoundFeedback.play(.pin)

        case .save(let cgImage):
            if Self.presentSavePanel(for: cgImage) { record(cgImage, source: .screenshot) }

        case .beautify(let cgImage):
            record(cgImage, source: .screenshot)
            BeautifyWindowController.shared.present(cgImage: cgImage)

        case .qrCode(let cgImage):
            BarcodeService.scanAndPresent(cgImage: cgImage)

        case .translate(let cgImage, let anchorGlobalFrame):
            record(cgImage, source: .ocr)
            TranslateResultWindowController.shared.translateImage(cgImage, anchorGlobalFrame: anchorGlobalFrame)

        case .askAI(let cgImage):
            record(cgImage, source: .screenshot)
            AIChatWindowController.shared.askWithImage(cgImage)

        case .scrollCapture(let capture, let localRect):
            ScrollingCaptureController.shared.beginSession(displayCapture: capture, localRect: localRect)

        case .recordRegion(let capture, let localRect):
            RegionRecorderController.shared.beginRecording(displayCapture: capture, localRect: localRect)

        case .selectedRegion(let capture, let localRect):
            let cb = regionPickerCallback
            regionPickerCallback = nil
            cb?(capture, localRect)

        case .ocr(let cgImage):
            let recorded = record(cgImage, source: .ocr)
            Self.runOCR(cgImage, historyItemID: recorded?.id)
        }
    }

    static func quickOCR(_ image: CGImage) {
        runOCR(image, forceCopy: true)
    }

    static func runOCR(_ image: CGImage, historyItemID: UUID? = nil, forceCopy: Bool = false) {
        let policy = OCRClipboardPolicy(initialChangeCount: NSPasteboard.general.changeCount)
        let originalID = CapturePrivacy.isPrivate(image) ? nil : historyItemID
        ToastHUD.shared.show(L10n.t("Recognizing text offline…", zh: "正在离线识别文字…"), symbol: "doc.text.viewfinder", accent: .systemBlue, duration: 1.5)
        Task { @MainActor in
            do {
                let result = try await OCRService.recognizeText(in: image, accurate: true)
                let id = CapturePrivacy.isPrivate(image) ? nil : originalID
                let pasteboard = NSPasteboard.general
                let outcome = policy.copy(
                    result.fullText,
                    autoCopyEnabled: AppSettings.shared.autoCopyOCRResult,
                    forceCopy: forceCopy,
                    currentChangeCount: pasteboard.changeCount
                ) { text in
                    pasteboard.clearContents()
                    return pasteboard.setString(text, forType: .string)
                }
                if let id, outcome != .skippedEmpty {
                    HistoryManager.shared.updateOCRText(result.fullText, for: id)
                }
                switch outcome {
                case .copied:
                    if forceCopy {
                        ToastHUD.shared.show(L10n.t("Copied text", zh: "文字已复制"))
                        return
                    }
                    SoundFeedback.play(.copy)
                case .skippedEmpty:
                    ToastHUD.shared.show(L10n.t("No text found", zh: "未识别到文字"))
                case .skippedPasteboardChanged:
                    ToastHUD.shared.show(L10n.t("New clipboard content kept", zh: "剪贴板已更新，已保留新内容"))
                case .writeFailed:
                    ToastHUD.shared.show(L10n.t("Could not copy text", zh: "文字复制失败"), symbol: "exclamationmark.triangle", accent: .systemOrange)
                case .skippedDisabled:
                    break
                }
                OCRResultWindowController.shared.present(cgImage: image, result: result, historyItemID: id)
            } catch {
                SoundFeedback.play(.error)
                ToastHUD.shared.show(
                    L10n.t("Text recognition failed: \(error.localizedDescription)", zh: "文字识别失败：\(error.localizedDescription)"),
                    symbol: "exclamationmark.triangle.fill", accent: .systemRed, duration: 2.5
                )
            }
        }
    }

    static func copyImageToPasteboard(_ cgImage: CGImage) {
        let pb = NSPasteboard.general
        pb.clearContents()

        let rep = NSBitmapImageRep(cgImage: cgImage)
        if let pngData = rep.representation(using: .png, properties: [:]) {
            pb.setData(pngData, forType: .png)
        }
        if let tiffData = rep.tiffRepresentation {
            pb.setData(tiffData, forType: .tiff)
        }
    }

    @discardableResult static func presentSavePanel(for cgImage: CGImage, protecting original: URL? = nil) -> Bool {
        let settings = AppSettings.shared
        let format = settings.defaultSaveFormat

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let defaultName = "PeekatShot_\(formatter.string(from: Date())).\(format.fileExtension)"

        let panel = NSSavePanel()
        panel.title = L10n.t("Save Screenshot", zh: "保存截图")
        panel.nameFieldStringValue = defaultName
        panel.directoryURL = URL(fileURLWithPath: settings.defaultSaveDirectory)
        panel.canCreateDirectories = true
        let export = ImageExportAccessory(image: cgImage, format: format, jpegQuality: settings.jpegQuality, protecting: original)
        export.install(in: panel)
        defer { export.cancel() }

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            try export.write(to: url)
            SoundFeedback.play(.save)
            ToastHUD.shared.show(L10n.t("Saved to \(url.lastPathComponent)", zh: "已保存至 \(url.lastPathComponent)"), symbol: "square.and.arrow.down.fill")
            return true
        } catch {
            SoundFeedback.play(.error)
            ToastHUD.shared.show(error.localizedDescription, symbol: "exclamationmark.triangle.fill", accent: .systemRed)
        }
        return false
    }
}
