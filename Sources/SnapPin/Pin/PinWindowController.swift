import Foundation
import AppKit
import SnapPinCore

/// 单个置顶贴图浮窗控制器：
/// - 滚轮缩放（10% ~ 800%）、Option/Ctrl+滚轮调透明度（15% ~ 100%）
/// - 拖拽移动、顺时针旋转 90°、水平/垂直翻转、缩略图折叠、鼠标穿透
/// - ⌘C 复制、⌘S 保存、O 离线 OCR 识别、Esc/双击关闭
@MainActor
final class PinWindowController: NSWindowController, NSWindowDelegate {
    private var currentCGImage: CGImage
    private let baseLogicalSize: CGSize
    private var zoomScale: CGFloat = 1.0
    private var pinOpacity: CGFloat = 1.0
    private var hasBorder: Bool = true
    private var isThumbnailMode: Bool = false
    private var frameBeforeThumbnail: CGRect?
    private(set) var isClickThrough: Bool = false
    private var isTextSelectionMode: Bool = false
    private var cachedOCRBoxes: [OCRTextBox]?
    private var annotationEditorController: PinAnnotationWindowController?

    private let onClosed: (PinWindowController) -> Void
    private var pinView: PinContentView!
    private var actionsPanel: NSPanel?
    private var pendingActionsHide: DispatchWorkItem?

    init(cgImage: CGImage, initialFrame: CGRect, onClosed: @escaping (PinWindowController) -> Void) {
        self.currentCGImage = cgImage
        self.baseLogicalSize = initialFrame.size
        self.onClosed = onClosed

        let panel = PinPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hasShadow = AppSettings.shared.pinDefaultShadow
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        super.init(window: panel)

        let content = PinContentView(frame: NSRect(origin: .zero, size: initialFrame.size), cgImage: cgImage)
        content.controller = self
        panel.contentView = content
        self.pinView = content
        panel.delegate = self
        panel.setFrame(initialFrame, display: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func closePin() {
        hideActions()
        window?.orderOut(nil)
        window?.close()
        onClosed(self)
    }

    func setPinVisible(_ visible: Bool) {
        if visible {
            window?.orderFrontRegardless()
        } else {
            hideActions()
            window?.orderOut(nil)
        }
    }

    var visibleActionsWindowNumber: Int? {
        guard let actionsPanel, actionsPanel.isVisible else { return nil }
        return actionsPanel.windowNumber
    }

    func refreshActions() {
        guard let pin = window, pin.isVisible, !isThumbnailMode, !isClickThrough else {
            hideActions()
            return
        }
        let bar = pinView.activeActions
        let size = bar.fittingSize
        guard let screen = pin.screen,
              let frame = Self.actionsFrame(size: size, outside: pin.frame, within: screen.visibleFrame) else {
            hideActions()
            return
        }

        let panel: NSPanel
        if let existing = actionsPanel {
            panel = existing
        } else {
            panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.level = pin.level
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.isExcludedFromWindowsMenu = true
            panel.collectionBehavior = pin.collectionBehavior
            panel.contentView = PinActionsHost(
                onEnter: { [weak self] in self?.pendingActionsHide?.cancel() },
                onExit: { [weak self] in self?.scheduleActionsHide() }
            )
            actionsPanel = panel
        }
        guard let host = panel.contentView as? PinActionsHost else { return }
        host.show(bar, size: size)
        panel.setFrame(frame, display: true)
        if panel.parent == nil {
            pin.addChildWindow(panel, ordered: .above)
        }
        panel.orderFront(nil)
    }

    func pinHoverChanged(_ isHovering: Bool) {
        if isHovering {
            pendingActionsHide?.cancel()
            refreshActions()
        } else {
            scheduleActionsHide()
        }
    }

    private func scheduleActionsHide() {
        pendingActionsHide?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hideActions() }
        pendingActionsHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: work)
    }

    private func hideActions() {
        pendingActionsHide?.cancel()
        pendingActionsHide = nil
        if let panel = actionsPanel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
    }

    private func keepActionsAligned() {
        if actionsPanel?.isVisible == true { refreshActions() }
    }

    func windowDidMove(_ notification: Notification) { keepActionsAligned() }
    func windowDidResize(_ notification: Notification) { keepActionsAligned() }
    func windowDidChangeScreen(_ notification: Notification) { keepActionsAligned() }

    static func actionsFrame(size: CGSize, outside pin: CGRect, within screen: CGRect) -> CGRect? {
        guard size.width > 0, size.height > 0,
              size.width <= screen.width, size.height <= screen.height else { return nil }
        let gap: CGFloat = 4
        let x = min(max(pin.maxX - size.width, screen.minX), screen.maxX - size.width)
        let y = min(max(pin.minY, screen.minY), screen.maxY - size.height)
        let origins = [
            CGPoint(x: x, y: pin.minY - gap - size.height),
            CGPoint(x: x, y: pin.maxY + gap),
            CGPoint(x: pin.maxX + gap, y: y),
            CGPoint(x: pin.minX - gap - size.width, y: y)
        ]
        return origins.map { CGRect(origin: $0, size: size) }.first { screen.contains($0) }
    }

    // MARK: - Zoom & Opacity

    func adjustZoom(delta: CGFloat) {
        guard !isThumbnailMode else { return }
        let factor: CGFloat = delta > 0 ? 1.08 : (1.0 / 1.08)
        setZoomScale(zoomScale * factor)
    }

    func setZoomScale(_ newScale: CGFloat) {
        guard let win = window else { return }
        if isThumbnailMode {
            toggleThumbnailMode()
        }
        let clamped = min(max(newScale, 0.10), 8.0)
        zoomScale = clamped

        let aspect = CGFloat(currentCGImage.width) / max(CGFloat(currentCGImage.height), 1)
        let targetW = max(baseLogicalSize.width * clamped, 32)
        let targetH = max(targetW / aspect, 24)

        let oldFrame = win.frame
        let newOrigin = CGPoint(
            x: oldFrame.midX - targetW / 2,
            y: oldFrame.midY - targetH / 2
        )
        win.setFrame(NSRect(origin: newOrigin, size: NSSize(width: targetW, height: targetH)), display: true)
        pinView.showOverlayBadge("\(Int((zoomScale * 100).rounded()))%")
    }

    func syncZoomScaleFromCurrentFrame() {
        guard let win = window, baseLogicalSize.width > 1 else { return }
        zoomScale = min(max(win.frame.width / baseLogicalSize.width, 0.10), 8.0)
        pinView.showOverlayBadge("\(Int((zoomScale * 100).rounded()))%")
    }

    func adjustOpacity(delta: CGFloat) {
        let step: CGFloat = delta > 0 ? 0.06 : -0.06
        setOpacity(pinOpacity + step)
    }

    func setOpacity(_ value: CGFloat) {
        pinOpacity = min(max(value, 0.15), 1.0)
        window?.alphaValue = pinOpacity
        pinView.showOverlayBadge(L10n.t("Opacity \(Int((pinOpacity * 100).rounded()))%", zh: "透明度 \(Int((pinOpacity * 100).rounded()))%"))
    }

    // MARK: - Transforms (Rotate / Flip)

    func rotateClockwise90() {
        guard let rotated = Self.transformImage(currentCGImage, mode: .rotate90CW) else { return }
        currentCGImage = rotated
        cachedOCRBoxes = nil
        setTextSelectionMode(false)
        pinView.updateImage(rotated)
        if let win = window, !isThumbnailMode {
            let old = win.frame
            let newSize = NSSize(width: old.height, height: old.width)
            let newOrigin = NSPoint(x: old.midX - newSize.width / 2, y: old.midY - newSize.height / 2)
            win.setFrame(NSRect(origin: newOrigin, size: newSize), display: true)
        }
        pinView.showOverlayBadge(L10n.t("Rotated 90° clockwise", zh: "顺时针 90°"))
    }

    func flipHorizontal() {
        guard let flipped = Self.transformImage(currentCGImage, mode: .flipH) else { return }
        currentCGImage = flipped
        cachedOCRBoxes = nil
        setTextSelectionMode(false)
        pinView.updateImage(flipped)
        pinView.showOverlayBadge(L10n.t("Flipped horizontally", zh: "水平翻转"))
    }

    func flipVertical() {
        guard let flipped = Self.transformImage(currentCGImage, mode: .flipV) else { return }
        currentCGImage = flipped
        cachedOCRBoxes = nil
        setTextSelectionMode(false)
        pinView.updateImage(flipped)
        pinView.showOverlayBadge(L10n.t("Flipped vertically", zh: "垂直翻转"))
    }

    // MARK: - Appearance & Modes

    func toggleShadow() {
        guard let win = window else { return }
        win.hasShadow.toggle()
        win.invalidateShadow()
    }

    func toggleBorder() {
        hasBorder.toggle()
        pinView.showSubtleBorder = hasBorder
        pinView.needsDisplay = true
    }

    func toggleThumbnailMode() {
        guard let win = window else { return }
        isThumbnailMode.toggle()
        if isThumbnailMode {
            hideActions()
            frameBeforeThumbnail = win.frame
            let thumbSize: CGFloat = 76
            let newOrigin = NSPoint(x: win.frame.minX, y: win.frame.maxY - thumbSize)
            win.setFrame(NSRect(origin: newOrigin, size: NSSize(width: thumbSize, height: thumbSize)), display: true, animate: true)
            pinView.isThumbnail = true
        } else {
            let restore = frameBeforeThumbnail ?? NSRect(origin: win.frame.origin, size: baseLogicalSize)
            win.setFrame(restore, display: true, animate: true)
            pinView.isThumbnail = false
        }
    }

    func setClickThrough(_ enabled: Bool) {
        isClickThrough = enabled
        window?.ignoresMouseEvents = enabled
        if enabled {
            hideActions()
            ToastHUD.shared.show(L10n.t("Click-through enabled. Restore interaction in the menu bar.", zh: "已开启鼠标穿透（可在菜单栏恢复）"), symbol: "cursorarrow.rays", accent: .systemBlue, duration: 2.2)
        }
    }

    // MARK: - Actions

    func handleDoubleClick() {
        if isThumbnailMode {
            toggleThumbnailMode()
            return
        }
        switch AppSettings.shared.pinDoubleClickAction {
        case .close:
            closePin()
        case .toggleThumbnail:
            toggleThumbnailMode()
        case .copyImage:
            copyImage()
        }
    }

    func copyImage() {
        CaptureCoordinator.copyImageToPasteboard(currentCGImage)
        SoundFeedback.play(.copy)
        ToastHUD.shared.show(L10n.t("Copied pinned image", zh: "已复制贴图到剪贴板"))
    }

    func saveImage() {
        CaptureCoordinator.presentSavePanel(for: currentCGImage)
    }

    func runOCR() {
        let img = currentCGImage
        ToastHUD.shared.show(L10n.t("Recognizing text offline…", zh: "正在离线识别贴图文字..."), symbol: "doc.text.viewfinder", accent: .systemBlue, duration: 1.4)
        Task {
            do {
                let result = try await OCRService.recognizeText(in: img, accurate: true)
                if AppSettings.shared.autoCopyOCRResult && !result.fullText.isEmpty {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(result.fullText, forType: .string)
                    SoundFeedback.play(.copy)
                }
                OCRResultWindowController.shared.present(cgImage: img, result: result, historyItemID: nil)
            } catch {
                SoundFeedback.play(.error)
                ToastHUD.shared.show(error.localizedDescription, symbol: "exclamationmark.triangle.fill", accent: .systemRed)
            }
        }
    }

    func openAnnotationEditor() {
        let anchor = window?.frame ?? CGRect(x: 200, y: 200, width: 480, height: 320)
        let project = EditableCapture.draft(currentCGImage)
        hideActions()
        let editor = PinAnnotationWindowController(
            cgImage: project?.base ?? currentCGImage, anchorFrame: anchor, items: project?.items ?? []
        ) { [weak self] updated in
            guard let self else { return }
            self.currentCGImage = updated
            self.cachedOCRBoxes = nil
            self.setTextSelectionMode(false)
            self.pinView.updateImage(updated)
            HistoryManager.shared.record(cgImage: updated, source: .pin)
            SoundFeedback.play(.pin)
            ToastHUD.shared.show(L10n.t("Updated pinned image annotations", zh: "贴图标注已更新"))
            self.annotationEditorController = nil
        }
        annotationEditorController = editor
        NSApp.activate(ignoringOtherApps: true)
        editor.showWindow(nil)
    }

    func openBeautifier() {
        BeautifyWindowController.shared.present(cgImage: currentCGImage)
    }

    func scanQRCode() {
        BarcodeService.scanAndPresent(cgImage: currentCGImage)
    }

    func translatePin() {
        TranslateResultWindowController.shared.translateImage(currentCGImage, anchorGlobalFrame: window?.frame)
    }

    func translateSelectedText(_ text: String) {
        TranslateResultWindowController.shared.translateText(text, anchorGlobalFrame: window?.frame)
    }

    func extractTable() {
        TableResultWindowController.shared.extractAndPresent(cgImage: currentCGImage)
    }

    /// 切换贴图内沉浸式划词模式（PixPin 招牌：像网页一样直接在贴图上拖选任意文字并 ⌘C 复制）
    func toggleTextSelectionMode() {
        setTextSelectionMode(!isTextSelectionMode)
    }

    func setTextSelectionMode(_ enabled: Bool) {
        if !enabled {
            isTextSelectionMode = false
            window?.isMovableByWindowBackground = true
            pinView.exitTextSelectionMode()
            return
        }

        isTextSelectionMode = true
        window?.isMovableByWindowBackground = false
        if let cached = cachedOCRBoxes {
            pinView.enterTextSelectionMode(boxes: cached)
            pinView.showOverlayBadge(L10n.t("Select text · ⌘C to copy · S or Esc to exit", zh: "划词模式：拖选文字 ⌘C 复制，S/Esc 退出"))
            return
        }

        let img = currentCGImage
        pinView.showOverlayBadge(L10n.t("Preparing text selection…", zh: "正在建立文字图层..."))
        Task { [weak self] in
            guard let self else { return }
            do {
                let boxes = try await OCRService.recognizeTextBoxes(in: img, accurate: true)
                self.cachedOCRBoxes = boxes
                guard self.isTextSelectionMode else { return }
                if boxes.isEmpty {
                    self.setTextSelectionMode(false)
                    ToastHUD.shared.show(L10n.t("No selectable text found in this image", zh: "贴图中未检测到可划选的文字"), symbol: "text.cursor", accent: .systemOrange)
                } else {
                    self.pinView.enterTextSelectionMode(boxes: boxes)
                    self.pinView.showOverlayBadge(L10n.t("Found \(boxes.count) text regions · Select text and press ⌘C to copy", zh: "已识别 \(boxes.count) 处文字 · 拖选后 ⌘C 复制"))
                }
            } catch {
                self.setTextSelectionMode(false)
                ToastHUD.shared.show(L10n.t("Could not prepare text selection", zh: "文字图层构建失败"), symbol: "exclamationmark.triangle.fill", accent: .systemRed)
            }
        }
    }

    func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        let selectItem = NSMenuItem(
            title: isTextSelectionMode ? L10n.t("Exit Text Selection (S)", zh: "退出划词模式 (S)") : L10n.t("Select Text to Copy or Translate (S)", zh: "划词复制 / 局部翻译 (S)"),
            action: #selector(menuToggleTextSelect),
            keyEquivalent: ""
        )
        selectItem.state = isTextSelectionMode ? .on : .off
        selectItem.target = self
        menu.addItem(selectItem)
        menu.addItem(withTitle: L10n.t("Translate Image (F)", zh: "原地翻译全图 (F)"), action: #selector(menuTranslate), keyEquivalent: "").target = self
        menu.addItem(withTitle: L10n.t("Edit Annotations (E)", zh: "二次标注 (E)"), action: #selector(menuAnnotate), keyEquivalent: "").target = self
        menu.addItem(withTitle: L10n.t("Screenshot Studio (B)", zh: "截图美化 (B)"), action: #selector(menuBeautify), keyEquivalent: "").target = self
        menu.addItem(.separator())

        menu.addItem(withTitle: L10n.t("Copy Image (⌘C)", zh: "复制图片 (⌘C)"), action: #selector(menuCopy), keyEquivalent: "").target = self
        menu.addItem(withTitle: L10n.t("Recognize Text (O)", zh: "OCR 识字 (O)"), action: #selector(menuOCR), keyEquivalent: "").target = self
        menu.addItem(withTitle: L10n.t("Recognize Table (Excel / Markdown)", zh: "识别为表格 (Excel / Markdown)"), action: #selector(menuTable), keyEquivalent: "").target = self
        menu.addItem(withTitle: L10n.t("Scan QR Code (Q)", zh: "识别二维码 (Q)"), action: #selector(menuQRCode), keyEquivalent: "").target = self
        menu.addItem(withTitle: L10n.t("Save As… (⌘S)", zh: "另存为... (⌘S)"), action: #selector(menuSave), keyEquivalent: "").target = self
        menu.addItem(.separator())

        // 全部平铺直出，方便直接看到和使用每一项能力
        let zoomMenu = NSMenu()
        for pct in [50, 75, 100, 150, 200] {
            let item = NSMenuItem(title: "\(pct)%", action: #selector(menuSetZoom(_:)), keyEquivalent: "")
            item.tag = pct
            item.target = self
            zoomMenu.addItem(item)
        }
        let zoomItem = NSMenuItem(title: L10n.t("Zoom (\(Int((zoomScale * 100).rounded()))%)", zh: "缩放比例（当前 \(Int((zoomScale * 100).rounded()))%）"), action: nil, keyEquivalent: "")
        zoomItem.submenu = zoomMenu
        menu.addItem(zoomItem)

        let opacityMenu = NSMenu()
        for pct in [100, 80, 60, 40, 20] {
            let item = NSMenuItem(title: "\(pct)%", action: #selector(menuSetOpacity(_:)), keyEquivalent: "")
            item.tag = pct
            item.target = self
            opacityMenu.addItem(item)
        }
        let opacityItem = NSMenuItem(title: L10n.t("Opacity (\(Int((pinOpacity * 100).rounded()))%)", zh: "不透明度（当前 \(Int((pinOpacity * 100).rounded()))%）"), action: nil, keyEquivalent: "")
        opacityItem.submenu = opacityMenu
        menu.addItem(opacityItem)

        menu.addItem(.separator())
        menu.addItem(withTitle: L10n.t("Rotate 90° Clockwise (R)", zh: "顺时针旋转 90° (R)"), action: #selector(menuRotate), keyEquivalent: "").target = self
        menu.addItem(withTitle: L10n.t("Flip Horizontally (H)", zh: "水平翻转 (H)"), action: #selector(menuFlipH), keyEquivalent: "").target = self
        menu.addItem(withTitle: L10n.t("Flip Vertically (V)", zh: "垂直翻转 (V)"), action: #selector(menuFlipV), keyEquivalent: "").target = self
        menu.addItem(.separator())

        let thumbItem = NSMenuItem(title: isThumbnailMode ? L10n.t("Expand to Original Size", zh: "展开原始尺寸") : L10n.t("Collapse to Thumbnail", zh: "折叠为缩略图"), action: #selector(menuToggleThumb), keyEquivalent: "")
        thumbItem.target = self
        menu.addItem(thumbItem)

        let shadowItem = NSMenuItem(title: L10n.t("Show Window Shadow", zh: "显示窗口阴影"), action: #selector(menuToggleShadow), keyEquivalent: "")
        shadowItem.state = (window?.hasShadow == true) ? .on : .off
        shadowItem.target = self
        menu.addItem(shadowItem)

        let borderItem = NSMenuItem(title: L10n.t("Show Border", zh: "显示细边框"), action: #selector(menuToggleBorder), keyEquivalent: "")
        borderItem.state = hasBorder ? .on : .off
        borderItem.target = self
        menu.addItem(borderItem)

        let ghostItem = NSMenuItem(title: L10n.t("Enable Click-Through (Restore in Menu Bar)", zh: "开启鼠标穿透（可在菜单栏恢复）"), action: #selector(menuEnableClickThrough), keyEquivalent: "")
        ghostItem.target = self
        menu.addItem(ghostItem)

        menu.addItem(.separator())
        menu.addItem(withTitle: L10n.t("Close Pin (Esc)", zh: "关闭此贴图 (Esc)"), action: #selector(menuClose), keyEquivalent: "").target = self
        return menu
    }

    @objc private func menuToggleTextSelect() { toggleTextSelectionMode() }
    @objc private func menuAnnotate() { openAnnotationEditor() }
    @objc private func menuBeautify() { openBeautifier() }
    @objc private func menuTable() { extractTable() }
    @objc private func menuTranslate() { translatePin() }
    @objc private func menuQRCode() { scanQRCode() }
    @objc private func menuCopy() { copyImage() }
    @objc private func menuOCR() { runOCR() }
    @objc private func menuSave() { saveImage() }
    @objc private func menuSetZoom(_ sender: NSMenuItem) { setZoomScale(CGFloat(sender.tag) / 100.0) }
    @objc private func menuSetOpacity(_ sender: NSMenuItem) { setOpacity(CGFloat(sender.tag) / 100.0) }
    @objc private func menuRotate() { rotateClockwise90() }
    @objc private func menuFlipH() { flipHorizontal() }
    @objc private func menuFlipV() { flipVertical() }
    @objc private func menuToggleThumb() { toggleThumbnailMode() }
    @objc private func menuToggleShadow() { toggleShadow() }
    @objc private func menuToggleBorder() { toggleBorder() }
    @objc private func menuEnableClickThrough() { setClickThrough(true) }
    @objc private func menuClose() { closePin() }

    private enum TransformMode { case rotate90CW, flipH, flipV }

    private static func transformImage(_ image: CGImage, mode: TransformMode) -> CGImage? {
        let w = image.width
        let h = image.height
        let outW = (mode == .rotate90CW) ? h : w
        let outH = (mode == .rotate90CW) ? w : h
        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }

        switch mode {
        case .rotate90CW:
            ctx.translateBy(x: 0, y: CGFloat(outH))
            ctx.rotate(by: -.pi / 2)
        case .flipH:
            ctx.translateBy(x: CGFloat(outW), y: 0)
            ctx.scaleBy(x: -1, y: 1)
        case .flipV:
            ctx.translateBy(x: 0, y: CGFloat(outH))
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}

private final class PinPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class PinActionsHost: NSView {
    private let onEnter: () -> Void
    private let onExit: () -> Void

    init(onEnter: @escaping () -> Void, onExit: @escaping () -> Void) {
        self.onEnter = onEnter
        self.onExit = onExit
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ bar: NSStackView, size: CGSize) {
        if bar.superview !== self {
            subviews = []
            addSubview(bar)
        }
        bar.frame = CGRect(origin: .zero, size: size)
    }

    override func mouseEntered(with event: NSEvent) { onEnter() }
    override func mouseExited(with event: NSEvent) { onExit() }
}

@MainActor
private final class PinContentView: NSView {
    weak var controller: PinWindowController?
    private var cgImage: CGImage
    var showSubtleBorder: Bool = true
    var isThumbnail: Bool = false {
        didSet {
            layer?.cornerRadius = isThumbnail ? 10 : 4
            needsDisplay = true
        }
    }

    private let badgeLabel = NSTextField(labelWithString: "")
    private var badgeHideWorkItem: DispatchWorkItem?
    private let hoverQuickBar = NSStackView()
    private var hoverSelectButton: NSButton?
    private let selectionActionBar = NSStackView()
    private var isHovering: Bool = false
    private var trackingArea: NSTrackingArea?
    var activeActions: NSStackView { selectionActionBar.isHidden ? hoverQuickBar : selectionActionBar }

    // 沉浸式划词模式状态
    private var textSelectActive: Bool = false
    private var ocrBoxes: [OCRTextBox] = []
    private var selectedBoxIndices: Set<Int> = []
    private var dragSelectStart: CGPoint?
    private var dragSelectRect: CGRect?

    override var mouseDownCanMoveWindow: Bool {
        !textSelectActive
    }

    func enterTextSelectionMode(boxes: [OCRTextBox]) {
        textSelectActive = true
        ocrBoxes = boxes
        selectedBoxIndices.removeAll()
        dragSelectStart = nil
        dragSelectRect = nil
        selectionActionBar.isHidden = true
        hoverSelectButton?.title = L10n.t("Exit", zh: "退出")
        hoverSelectButton?.layer?.backgroundColor = NSColor.systemCyan.withAlphaComponent(0.85).cgColor
        if isHovering || controller?.visibleActionsWindowNumber != nil { controller?.refreshActions() }
        NSCursor.iBeam.set()
        needsDisplay = true
    }

    func exitTextSelectionMode() {
        textSelectActive = false
        selectedBoxIndices.removeAll()
        dragSelectStart = nil
        dragSelectRect = nil
        selectionActionBar.isHidden = true
        hoverSelectButton?.title = L10n.t("Select Text", zh: "划词")
        hoverSelectButton?.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        if isHovering || controller?.visibleActionsWindowNumber != nil { controller?.refreshActions() }
        NSCursor.arrow.set()
        needsDisplay = true
    }

    private func viewRect(for box: OCRTextBox) -> CGRect {
        // PinContentView 默认非 flipped（左下角原点），而 OCRTextBox.normalizedRect 为左上角原点
        let r = box.normalizedRect
        return CGRect(
            x: r.minX * bounds.width,
            y: (1.0 - r.maxY) * bounds.height,
            width: r.width * bounds.width,
            height: r.height * bounds.height
        )
    }

    private func copySelectedOCRTextIfAny() -> Bool {
        guard textSelectActive, !selectedBoxIndices.isEmpty else { return false }
        let ordered = selectedBoxIndices.sorted()
        let text = ordered.map { ocrBoxes[$0].text }.joined(separator: "\n")
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        SoundFeedback.play(.copy)
        ToastHUD.shared.show(L10n.t("Copied selection (\(text.count) characters)", zh: "已复制划选文字（\(text.count) 字）"), symbol: "text.cursor", accent: .systemCyan)
        return true
    }

    init(frame: NSRect, cgImage: CGImage) {
        self.cgImage = cgImage
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.masksToBounds = true
        setupBadge()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    private func setupBadge() {
        badgeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        badgeLabel.textColor = .white
        badgeLabel.backgroundColor = NSColor.black.withAlphaComponent(0.72)
        badgeLabel.drawsBackground = true
        badgeLabel.alignment = .center
        badgeLabel.wantsLayer = true
        badgeLabel.layer?.cornerRadius = 6
        badgeLabel.layer?.masksToBounds = true
        badgeLabel.alphaValue = 0
        addSubview(badgeLabel)

        // 操作条由贴图外部的子面板承载。
        hoverQuickBar.orientation = .horizontal
        hoverQuickBar.spacing = 4
        hoverQuickBar.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
        hoverQuickBar.wantsLayer = true
        hoverQuickBar.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        hoverQuickBar.layer?.cornerRadius = 7
        hoverQuickBar.layer?.borderWidth = 0.6
        hoverQuickBar.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor

        let selectBtn = makePinQuickBtn(L10n.t("Select Text", zh: "划词")) { [weak self] in self?.controller?.toggleTextSelectionMode() }
        self.hoverSelectButton = selectBtn
        let transBtn = makePinQuickBtn(L10n.t("Translate", zh: "翻译")) { [weak self] in
            guard let self else { return }
            if let selText = self.selectedOCRText() {
                self.controller?.translateSelectedText(selText)
            } else {
                self.controller?.translatePin()
            }
        }
        let editBtn = makePinQuickBtn(L10n.t("Annotate", zh: "标注")) { [weak self] in self?.controller?.openAnnotationEditor() }
        hoverQuickBar.addArrangedSubview(selectBtn)
        hoverQuickBar.addArrangedSubview(transBtn)
        hoverQuickBar.addArrangedSubview(editBtn)
        // 划词松手后在同一面板显示针对选中文字的操作。
        selectionActionBar.orientation = .horizontal
        selectionActionBar.spacing = 4
        selectionActionBar.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
        selectionActionBar.wantsLayer = true
        selectionActionBar.layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.94).cgColor
        selectionActionBar.layer?.cornerRadius = 8
        selectionActionBar.layer?.borderWidth = 0.8
        selectionActionBar.layer?.borderColor = NSColor.systemCyan.withAlphaComponent(0.7).cgColor
        selectionActionBar.isHidden = true

        let selCopyBtn = makePinQuickBtn(L10n.t("Copy", zh: "复制")) { [weak self] in
            _ = self?.copySelectedOCRTextIfAny()
            self?.selectionActionBar.isHidden = true
            self?.controller?.refreshActions()
        }
        selCopyBtn.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.9).cgColor
        let selTransBtn = makePinQuickBtn(L10n.t("Translate", zh: "翻译")) { [weak self] in
            guard let self, let text = self.selectedOCRText() else { return }
            self.selectionActionBar.isHidden = true
            self.controller?.refreshActions()
            self.controller?.translateSelectedText(text)
        }
        selTransBtn.layer?.backgroundColor = NSColor.systemIndigo.withAlphaComponent(0.9).cgColor
        let selExitBtn = makePinQuickBtn("✕") { [weak self] in
            self?.controller?.setTextSelectionMode(false)
        }
        selectionActionBar.addArrangedSubview(selCopyBtn)
        selectionActionBar.addArrangedSubview(selTransBtn)
        selectionActionBar.addArrangedSubview(selExitBtn)
    }

    private func showSelectionActions() {
        selectionActionBar.isHidden = !textSelectActive || selectedBoxIndices.isEmpty
        controller?.refreshActions()
    }

    private func makePinQuickBtn(_ title: String, action: @escaping () -> Void) -> NSButton {
        let btn = ActionButton(frame: .zero, onTap: action)
        btn.title = title
        btn.isBordered = false
        btn.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        btn.contentTintColor = .white
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 4
        btn.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        btn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            btn.widthAnchor.constraint(equalToConstant: max(34, btn.intrinsicContentSize.width + 8)),
            btn.heightAnchor.constraint(equalToConstant: 20)
        ])
        return btn
    }

    private func selectedOCRText() -> String? {
        guard textSelectActive, !selectedBoxIndices.isEmpty else { return nil }
        return selectedBoxIndices.sorted().map { ocrBoxes[$0].text }.joined(separator: "\n")
    }

    func updateImage(_ image: CGImage) {
        self.cgImage = image
        needsDisplay = true
    }

    func showOverlayBadge(_ text: String) {
        badgeHideWorkItem?.cancel()
        badgeLabel.stringValue = "  \(text)  "
        badgeLabel.sizeToFit()
        let bw = badgeLabel.frame.width + 6
        let bh = badgeLabel.frame.height + 6
        badgeLabel.frame = NSRect(x: (bounds.width - bw) / 2, y: (bounds.height - bh) / 2, width: bw, height: bh)
        badgeLabel.alphaValue = 1

        let work = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                self?.badgeLabel.animator().alphaValue = 0
            }
        }
        badgeHideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85, execute: work)
    }

    private enum PinResizeZone {
        case topLeft, topRight, bottomLeft, bottomRight
        case left, right, top, bottom
    }

    private var activeResizeZone: PinResizeZone?
    private var resizeStartMouseScreen: CGPoint = .zero
    private var resizeStartFrame: CGRect = .zero

    private func hitTestResizeZone(at pt: CGPoint) -> PinResizeZone? {
        guard !isThumbnail && !textSelectActive else { return nil }
        let edge: CGFloat = 10
        let corner: CGFloat = 15
        let nearL = pt.x <= corner
        let nearR = pt.x >= bounds.width - corner
        let nearB = pt.y <= corner
        let nearT = pt.y >= bounds.height - corner

        if nearL && nearT { return .topLeft }
        if nearR && nearT { return .topRight }
        if nearL && nearB { return .bottomLeft }
        if nearR && nearB { return .bottomRight }
        if pt.x <= edge { return .left }
        if pt.x >= bounds.width - edge { return .right }
        if pt.y <= edge { return .bottom }
        if pt.y >= bounds.height - edge { return .top }
        return nil
    }

    private func updateCursorForResize(at pt: CGPoint) {
        guard let zone = hitTestResizeZone(at: pt) else {
            NSCursor.arrow.set()
            return
        }
        switch zone {
        case .left, .right: NSCursor.resizeLeftRight.set()
        case .top, .bottom: NSCursor.resizeUpDown.set()
        default: NSCursor.crosshair.set()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        updateCursorForResize(at: pt)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        controller?.pinHoverChanged(true)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        controller?.pinHoverChanged(false)
        if activeResizeZone == nil {
            NSCursor.arrow.set()
        }
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        let pt = convert(event.locationInWindow, from: nil)
        if textSelectActive {
            dragSelectStart = pt
            dragSelectRect = CGRect(origin: pt, size: .zero)
            selectionActionBar.isHidden = true
            controller?.refreshActions()
            if let hitIdx = ocrBoxes.indices.first(where: { viewRect(for: ocrBoxes[$0]).contains(pt) }) {
                selectedBoxIndices = [hitIdx]
                if event.clickCount == 2 {
                    _ = copySelectedOCRTextIfAny()
                }
            } else {
                selectedBoxIndices.removeAll()
            }
            needsDisplay = true
            return
        }
        if event.clickCount == 2 {
            controller?.handleDoubleClick()
            return
        }
        // 四角/四边直接拖拽等比缩放贴图大小！
        if let zone = hitTestResizeZone(at: pt), let win = window {
            activeResizeZone = zone
            resizeStartMouseScreen = NSEvent.mouseLocation
            resizeStartFrame = win.frame
            win.isMovableByWindowBackground = false
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if let zone = activeResizeZone, let win = window {
            let cur = NSEvent.mouseLocation
            let dx = cur.x - resizeStartMouseScreen.x
            let dy = cur.y - resizeStartMouseScreen.y
            let aspect = CGFloat(cgImage.width) / max(CGFloat(cgImage.height), 1)

            var newW = resizeStartFrame.width
            var newH = resizeStartFrame.height

            switch zone {
            case .right, .topRight, .bottomRight:
                newW = max(resizeStartFrame.width + dx, 48)
                newH = max(newW / aspect, 32)
            case .left, .topLeft, .bottomLeft:
                newW = max(resizeStartFrame.width - dx, 48)
                newH = max(newW / aspect, 32)
            case .top:
                newH = max(resizeStartFrame.height + dy, 32)
                newW = max(newH * aspect, 48)
            case .bottom:
                newH = max(resizeStartFrame.height - dy, 32)
                newW = max(newH * aspect, 48)
            }

            var originX = resizeStartFrame.minX
            var originY = resizeStartFrame.minY
            switch zone {
            case .left, .topLeft, .bottomLeft:
                originX = resizeStartFrame.maxX - newW
            default:
                originX = resizeStartFrame.minX
            }
            switch zone {
            case .bottom, .bottomLeft, .bottomRight:
                originY = resizeStartFrame.maxY - newH
            default:
                originY = resizeStartFrame.minY
            }

            win.setFrame(NSRect(x: originX, y: originY, width: newW, height: newH), display: true)
            controller?.syncZoomScaleFromCurrentFrame()
            return
        }
        if textSelectActive, let start = dragSelectStart {
            let pt = convert(event.locationInWindow, from: nil)
            let rect = CoordinateConverter.normalizedRect(from: start, to: pt)
            dragSelectRect = rect
            selectedBoxIndices = Set(ocrBoxes.indices.filter { viewRect(for: ocrBoxes[$0]).intersects(rect) })
            needsDisplay = true
            return
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if activeResizeZone != nil {
            activeResizeZone = nil
            window?.isMovableByWindowBackground = !textSelectActive
            NSCursor.arrow.set()
            return
        }
        if textSelectActive {
            dragSelectStart = nil
            dragSelectRect = nil
            showSelectionActions()
            needsDisplay = true
            return
        }
        super.mouseUp(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeKey()
        if let menu = controller?.makeContextMenu() {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY
        guard abs(delta) > 0.01 else { return }
        if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.control) {
            controller?.adjustOpacity(delta: delta)
        } else {
            controller?.adjustZoom(delta: delta)
        }
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = (event.charactersIgnoringModifiers ?? "").lowercased()

        if event.keyCode == 53 { // Esc
            if textSelectActive {
                controller?.setTextSelectionMode(false)
            } else {
                controller?.closePin()
            }
            return
        }
        if textSelectActive && (event.keyCode == 36 || event.keyCode == 76) {
            _ = copySelectedOCRTextIfAny()
            return
        }
        if mods.contains(.command) && chars == "a" && textSelectActive {
            selectedBoxIndices = Set(ocrBoxes.indices)
            needsDisplay = true
            return
        }
        if mods.contains(.command) && chars == "c" {
            if copySelectedOCRTextIfAny() { return }
            controller?.copyImage()
            return
        }
        if mods.contains(.command) && chars == "s" {
            controller?.saveImage()
            return
        }
        if mods.contains(.command) && chars == "w" {
            controller?.closePin()
            return
        }
        if mods.contains(.command) && (chars == "=" || chars == "+") {
            controller?.adjustZoom(delta: 1)
            return
        }
        if mods.contains(.command) && chars == "-" {
            controller?.adjustZoom(delta: -1)
            return
        }
        if mods.contains(.command) && chars == "0" {
            controller?.setZoomScale(1.0)
            return
        }
        switch chars {
        case "1": controller?.setZoomScale(1.0)
        case "s": controller?.toggleTextSelectionMode()
        case "e": controller?.openAnnotationEditor()
        case "b": controller?.openBeautifier()
        case "f":
            if let selText = selectedOCRText() {
                controller?.translateSelectedText(selText)
            } else {
                controller?.translatePin()
            }
        case "q": controller?.scanQRCode()
        case "r": controller?.rotateClockwise90()
        case "h": controller?.flipHorizontal()
        case "v": controller?.flipVertical()
        case "o": controller?.runOCR()
        case "+", "=": controller?.adjustOpacity(delta: 1)
        case "-": controller?.adjustOpacity(delta: -1)
        default: super.keyDown(with: event)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: bounds)

        // 绘制贴图内沉浸式划词高亮叠加层
        if textSelectActive {
            for (idx, box) in ocrBoxes.enumerated() {
                let r = viewRect(for: box)
                let isSelected = selectedBoxIndices.contains(idx)
                let fill = isSelected
                    ? NSColor.systemBlue.withAlphaComponent(0.36).cgColor
                    : NSColor.systemCyan.withAlphaComponent(0.14).cgColor
                let stroke = isSelected
                    ? NSColor.systemBlue.withAlphaComponent(0.9).cgColor
                    : NSColor.systemCyan.withAlphaComponent(0.45).cgColor
                let path = CGPath(roundedRect: r, cornerWidth: 3, cornerHeight: 3, transform: nil)
                ctx.setFillColor(fill)
                ctx.addPath(path)
                ctx.fillPath()
                ctx.setStrokeColor(stroke)
                ctx.setLineWidth(isSelected ? 1.4 : 0.75)
                ctx.addPath(path)
                ctx.strokePath()
            }
            if let dragR = dragSelectRect, dragR.width > 1 || dragR.height > 1 {
                ctx.setFillColor(NSColor.systemBlue.withAlphaComponent(0.12).cgColor)
                ctx.fill(dragR)
                ctx.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.85).cgColor)
                ctx.setLineWidth(1.2)
                ctx.stroke(dragR)
            }
        }

        if showSubtleBorder || isHovering || isThumbnail || textSelectActive {
            let color: NSColor = textSelectActive
                ? NSColor.systemCyan.withAlphaComponent(0.95)
                : (isHovering
                    ? NSColor.controlAccentColor.withAlphaComponent(0.85)
                    : NSColor.white.withAlphaComponent(isThumbnail ? 0.55 : 0.22))
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth((isHovering || textSelectActive) ? 2.0 : 1.0)
            ctx.stroke(bounds.insetBy(dx: 0.5, dy: 0.5))
        }
    }
}
