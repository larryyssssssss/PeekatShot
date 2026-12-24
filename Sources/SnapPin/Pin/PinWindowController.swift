import Foundation
import AppKit
import SwiftUI
import SnapPinCore

/// 单个置顶贴图浮窗控制器：
/// - 滚轮缩放（10% ~ 800%）、Option/Ctrl+滚轮调透明度（15% ~ 100%）
/// - 拖拽移动、顺时针旋转 90°、水平/垂直翻转、缩略图折叠、鼠标穿透
/// - ⌘C 复制、⌘S 保存、O 离线 OCR 识别、Esc/双击关闭
@MainActor
final class PinWindowController: NSWindowController, NSWindowDelegate {
    private var sourceImage: CGImage
    private var orientedImage: CGImage?
    private var currentCGImage: CGImage {
        guard geometry.angle != 0 else { return sourceImage }
        if let orientedImage { return orientedImage }
        let output = Self.rasterize(sourceImage, angle: geometry.angle)
        orientedImage = output
        return output ?? sourceImage
    }

    private(set) var geometry: PinGeometry
    private var baseLogicalSize: CGSize
    private var zoomScale: CGFloat = 1.0
    private var pinOpacity: CGFloat = 1.0
    private var hasBorder: Bool = true
    private var isThumbnailMode: Bool = false
    private var frameBeforeThumbnail: CGRect?
    private(set) var isClickThrough: Bool = false
    private var isTextSelectionMode: Bool = false
    private var selectionGeneration = 0
    private var cachedOCRBoxes: [PinTextRegion]?
    private var annotationEditorController: PinAnnotationWindowController?

    private let onClosed: (PinWindowController) -> Void
    private var pinView: PinContentView!
    private var actionsPanel: NSPanel?
    private var pendingActionsHide: DispatchWorkItem?

    init(cgImage: CGImage, initialFrame: CGRect, onClosed: @escaping (PinWindowController) -> Void) {
        self.sourceImage = cgImage
        self.geometry = PinGeometry(size: initialFrame.size)
        self.baseLogicalSize = initialFrame.size
        self.onClosed = onClosed

        let outerFrame = geometry.windowFrame(center: CGPoint(x: initialFrame.midX, y: initialFrame.midY))
        let panel = PinPanel(
            contentRect: outerFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hasShadow = AppSettings.shared.pinDefaultShadow
        panel.acceptsMouseMovedEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        super.init(window: panel)

        let content = PinContentView(frame: NSRect(origin: .zero, size: outerFrame.size), cgImage: cgImage, geometry: geometry)
        content.controller = self
        panel.contentView = content
        panel.initialFirstResponder = content
        panel.onEscape = { [weak self] in self?.handleEscape() }
        self.pinView = content
        panel.delegate = self
        panel.setFrame(outerFrame, display: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        refreshActions()
        scheduleActionsHide(after: 2.8)
    }

    func handleEscape() {
        if pinView.dismissTextBreakdown() { return }
        if isTextSelectionMode { setTextSelectionMode(false) }
        else { closePin() }
    }

    func closePin() {
        setTextSelectionMode(false)
        hideActions()
        window?.orderOut(nil)
        window?.close()
        onClosed(self)
    }

    func setPinVisible(_ visible: Bool) {
        if visible {
            window?.orderFrontRegardless()
        } else {
            setTextSelectionMode(false)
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
              let frame = Self.actionsFrame(size: size, outside: pin.frame, within: screen.visibleFrame)
                ?? Self.actionsOverlayFrame(size: size, over: pin.frame, within: screen.visibleFrame) else {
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
            panel.hasShadow = true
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

    private func scheduleActionsHide(after delay: TimeInterval = 0.55) {
        pendingActionsHide?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hideActions() }
        pendingActionsHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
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

    static func actionsOverlayFrame(size: CGSize, over pin: CGRect, within screen: CGRect) -> CGRect? {
        let area = screen.insetBy(dx: 6, dy: 6)
        guard pin.intersects(area), size.width > 0, size.height > 0,
              size.width <= area.width, size.height <= area.height else { return nil }
        return CGRect(x: min(max(pin.midX - size.width / 2, area.minX), area.maxX - size.width),
                      y: min(max(pin.minY + PinGeometry.padding + 8, area.minY), area.maxY - size.height),
                      width: size.width, height: size.height)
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

        let aspect = CGFloat(sourceImage.width) / CGFloat(sourceImage.height)
        let targetW = max(baseLogicalSize.width * clamped, 32, 24 * aspect)
        let targetH = targetW / aspect

        let center = CGPoint(x: win.frame.midX, y: win.frame.midY)
        applyGeometry(PinGeometry(size: CGSize(width: targetW, height: targetH), angle: geometry.angle), center: center)
        showZoom()
    }

    func resize(_ next: PinGeometry, center: CGPoint) {
        applyGeometry(next, center: center)
        zoomScale = min(max(next.size.width / baseLogicalSize.width, 0.10), 8.0)
        showZoom()
    }

    private func showZoom() {
        pinView.showOverlayBadge("\(Int((zoomScale * 100).rounded()))%")
    }

    private func applyGeometry(_ next: PinGeometry, center: CGPoint) {
        let angleChanged = next.angle != geometry.angle
        geometry = next
        if angleChanged {
            orientedImage = nil
            cachedOCRBoxes = nil
            if isTextSelectionMode { setTextSelectionMode(false) }
        }
        guard let win = window else { return }
        if isThumbnailMode {
            pinView.setGeometry(thumbnailGeometry())
        } else {
            pinView.setGeometry(geometry)
            win.setFrame(geometry.windowFrame(center: center), display: true)
        }
    }

    private func thumbnailGeometry() -> PinGeometry {
        let size = geometry.rotatedSize
        let factor = 76 / max(size.width, size.height)
        return PinGeometry(size: CGSize(width: geometry.size.width * factor, height: geometry.size.height * factor),
                           angle: geometry.angle)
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
        rotate(to: geometry.angle - .pi / 2)
        pinView.showOverlayBadge(L10n.t("Rotated 90° clockwise", zh: "顺时针 90°"))
    }

    func rotate(to angle: CGFloat) {
        guard let win = window else { return }
        let next = PinGeometry(size: geometry.size, angle: PinGeometry.normalized(angle))
        applyGeometry(next, center: CGPoint(x: win.frame.midX, y: win.frame.midY))
    }

    func flipHorizontal() {
        flip(horizontal: true)
        pinView.showOverlayBadge(L10n.t("Flipped horizontally", zh: "水平翻转"))
    }

    func flipVertical() {
        flip(horizontal: false)
        pinView.showOverlayBadge(L10n.t("Flipped vertically", zh: "垂直翻转"))
    }

    private func flip(horizontal: Bool) {
        guard let flipped = Self.rasterize(sourceImage, angle: 0, flipHorizontal: horizontal, flipVertical: !horizontal) else {
            return
        }
        sourceImage = flipped
        orientedImage = nil
        cachedOCRBoxes = nil
        setTextSelectionMode(false)
        pinView.updateImage(flipped)
        rotate(to: -geometry.angle)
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
            setTextSelectionMode(false)
            hideActions()
            frameBeforeThumbnail = win.frame
            let thumbSize: CGFloat = 76
            let newOrigin = NSPoint(x: win.frame.minX + PinGeometry.padding,
                                    y: win.frame.maxY - PinGeometry.padding - thumbSize)
            pinView.isThumbnail = true
            pinView.setGeometry(thumbnailGeometry())
            win.setFrame(NSRect(origin: newOrigin, size: NSSize(width: thumbSize, height: thumbSize)), display: true, animate: true)
        } else {
            let previous = frameBeforeThumbnail ?? win.frame
            let center = CGPoint(x: previous.midX, y: previous.midY)
            pinView.isThumbnail = false
            pinView.setGeometry(geometry)
            win.setFrame(geometry.windowFrame(center: center), display: true, animate: true)
        }
    }

    func setClickThrough(_ enabled: Bool) {
        isClickThrough = enabled
        window?.ignoresMouseEvents = enabled
        if enabled {
            setTextSelectionMode(false)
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
            if self.geometry.angle != 0, let win = self.window {
                let size = self.geometry.rotatedSize
                self.baseLogicalSize = CGSize(width: size.width / self.zoomScale, height: size.height / self.zoomScale)
                let center = CGPoint(x: win.frame.midX, y: win.frame.midY)
                self.applyGeometry(PinGeometry(size: size), center: center)
            }
            self.sourceImage = updated
            self.orientedImage = nil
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

    /// 切换贴图内的文字选择模式。
    func toggleTextSelectionMode() {
        setTextSelectionMode(!isTextSelectionMode)
    }

    func setTextSelectionMode(_ enabled: Bool) {
        selectionGeneration += 1
        let generation = selectionGeneration
        if !enabled {
            isTextSelectionMode = false
            pinView.exitTextSelectionMode()
            return
        }

        guard !isThumbnailMode, !isClickThrough else { return }
        isTextSelectionMode = true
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
                let boxes = try await OCRService.recognizeSelectionRegions(in: img)
                guard self.selectionGeneration == generation else { return }
                self.cachedOCRBoxes = boxes.isEmpty ? nil : boxes
                if boxes.isEmpty {
                    self.setTextSelectionMode(false)
                    ToastHUD.shared.show(L10n.t("No selectable text found in this image", zh: "贴图中未检测到可划选的文字"), symbol: "text.cursor", accent: .systemOrange)
                } else {
                    self.pinView.enterTextSelectionMode(boxes: boxes)
                    self.pinView.showOverlayBadge(L10n.t("Found \(boxes.count) text regions · Select text and press ⌘C to copy", zh: "已识别 \(boxes.count) 处文字 · 拖选后 ⌘C 复制"))
                }
            } catch {
                guard self.selectionGeneration == generation else { return }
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

    static func rasterize(_ image: CGImage, angle: CGFloat, flipHorizontal: Bool = false,
                          flipVertical: Bool = false) -> CGImage? {
        let pixels = PinGeometry(size: CGSize(width: image.width, height: image.height), angle: angle)
        let size = pixels.rotatedSize
        let scale = min(1, sqrt(64_000_000 / (size.width * size.height)))
        let width = max(1, Int(ceil(size.width * scale - 1e-8)))
        let height = max(1, Int(ceil(size.height * scale - 1e-8)))
        let sourceColorSpace = image.colorSpace
        let rgbColorSpace = sourceColorSpace?.model == .rgb ? sourceColorSpace : nil
        let colorSpace = rgbColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: colorSpace, bitmapInfo: bitmapInfo) else { return nil }
        ctx.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        ctx.scaleBy(x: flipHorizontal ? -scale : scale, y: flipVertical ? -scale : scale)
        ctx.rotate(by: angle)
        ctx.interpolationQuality = .high
        ctx.draw(image, in: pixels.imageRect)
        guard let output = ctx.makeImage() else { return nil }
        CapturePrivacy.inherit(image, to: output)
        return output
    }

}

private final class PinPanel: EscapePanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class PinActionsHost: NSVisualEffectView {
    private let onEnter: () -> Void
    private let onExit: () -> Void

    init(onEnter: @escaping () -> Void, onExit: @escaping () -> Void) {
        self.onEnter = onEnter
        self.onExit = onExit
        super.init(frame: .zero)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = SnapPinTheme.cardCornerRadius
        layer?.masksToBounds = true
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
    private var geometry: PinGeometry
    var showSubtleBorder: Bool = true
    var isThumbnail: Bool = false {
        didSet {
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
    private var ocrBoxes: [PinTextRegion] = []
    private var textBreakdown: NSPopover?
    private var selectedBoxIndices: Set<Int> = []
    private var dragSelectStart: CGPoint?
    private var dragStartIndex: Int?
    private var dragSelectRect: CGRect?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func enterTextSelectionMode(boxes: [PinTextRegion]) {
        textSelectActive = true
        ocrBoxes = boxes
        selectedBoxIndices.removeAll()
        dragSelectStart = nil
        dragStartIndex = nil
        dragSelectRect = nil
        selectionActionBar.isHidden = true
        hoverSelectButton?.title = L10n.t("Exit Selection", zh: "退出划词")
        hoverSelectButton?.contentTintColor = .controlAccentColor
        if isHovering || controller?.visibleActionsWindowNumber != nil { controller?.refreshActions() }
        NSCursor.iBeam.set()
        needsDisplay = true
    }

    func exitTextSelectionMode() {
        dismissTextBreakdown()
        textSelectActive = false
        selectedBoxIndices.removeAll()
        dragSelectStart = nil
        dragStartIndex = nil
        dragSelectRect = nil
        selectionActionBar.isHidden = true
        hoverSelectButton?.title = L10n.t("Select Text", zh: "划词")
        hoverSelectButton?.contentTintColor = .labelColor
        if isHovering || controller?.visibleActionsWindowNumber != nil { controller?.refreshActions() }
        NSCursor.arrow.set()
        needsDisplay = true
    }

    private func viewRect(for box: PinTextRegion) -> CGRect {
        // PinContentView uses a bottom-left origin. OCR regions use a top-left origin.
        let r = box.normalizedRect
        let size = geometry.rotatedSize
        let x = bounds.midX - size.width / 2
        let y = bounds.midY - size.height / 2
        return CGRect(x: x + r.minX * size.width, y: y + (1 - r.maxY) * size.height,
                      width: r.width * size.width, height: r.height * size.height)
    }

    private func copySelectedOCRTextIfAny() -> Bool {
        guard let text = selectedOCRText() else { return false }
        copyOCRText(text)
        return true
    }

    private func copyOCRText(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        SoundFeedback.play(.copy)
        ToastHUD.shared.show(L10n.t("Copied selection (\(text.count) characters)", zh: "已复制划选文字（\(text.count) 字）"), symbol: "text.cursor", accent: .systemCyan)
    }

    init(frame: NSRect, cgImage: CGImage, geometry: PinGeometry) {
        self.cgImage = cgImage
        self.geometry = geometry
        super.init(frame: frame)
        wantsLayer = true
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

        setupActionBars()
    }

    private func setupActionBars() {
        let select = makePinQuickBtn(L10n.t("Select Text", zh: "划词"), symbol: "text.cursor") { [weak self] in
            self?.controller?.toggleTextSelectionMode()
        }
        hoverSelectButton = select
        let translate = makePinQuickBtn(L10n.t("Translate", zh: "翻译"), symbol: "globe") { [weak self] in
            guard let self else { return }
            if let text = self.selectedOCRText() {
                self.controller?.translateSelectedText(text)
            } else {
                self.controller?.translatePin()
            }
        }
        let annotate = makePinQuickBtn(L10n.t("Annotate", zh: "标注"), symbol: "pencil") { [weak self] in
            self?.controller?.openAnnotationEditor()
        }
        populate(hoverQuickBar, actions: [select, translate, annotate])

        let copy = makePinQuickBtn(L10n.t("Copy", zh: "复制"), symbol: "doc.on.doc") { [weak self] in
            _ = self?.copySelectedOCRTextIfAny()
            self?.selectionActionBar.isHidden = true
            self?.controller?.refreshActions()
        }
        copy.contentTintColor = .controlAccentColor
        let splitButton = makePinQuickBtn(L10n.t("Split", zh: "拆词"), symbol: "scissors") { [weak self] in
            self?.showTextBreakdown()
        }
        splitButton.setAccessibilityIdentifier("pin-split-text")
        let translateSelection = makePinQuickBtn(L10n.t("Translate", zh: "翻译"), symbol: "globe") { [weak self] in
            guard let self, let text = self.selectedOCRText() else { return }
            self.selectionActionBar.isHidden = true
            self.controller?.refreshActions()
            self.controller?.translateSelectedText(text)
        }
        let exit = makePinQuickBtn(L10n.t("Exit Selection", zh: "退出划词"), symbol: "arrow.uturn.backward") { [weak self] in
            self?.controller?.setTextSelectionMode(false)
        }
        exit.setAccessibilityIdentifier("pin-exit-selection")
        populate(selectionActionBar, actions: [copy, splitButton, translateSelection, exit])
        selectionActionBar.isHidden = true
    }

    private func populate(_ bar: NSStackView, actions: [NSButton]) {
        bar.orientation = .horizontal
        bar.alignment = .centerY
        bar.spacing = 4
        bar.edgeInsets = NSEdgeInsets(top: 5, left: 7, bottom: 5, right: 7)
        actions.forEach { bar.addArrangedSubview($0) }

        let divider = NSBox()
        divider.boxType = .separator
        divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
        divider.heightAnchor.constraint(equalToConstant: 16).isActive = true
        bar.addArrangedSubview(divider)
        let close = makePinQuickBtn(L10n.t("Close Pin", zh: "关闭贴图"), symbol: "xmark") { [weak self] in
            self?.controller?.closePin()
        }
        close.setAccessibilityIdentifier("pin-close")
        close.toolTip = L10n.t("Close this pinned image", zh: "关闭当前贴图")
        close.contentTintColor = .systemRed
        bar.addArrangedSubview(close)
    }

    private func showSelectionActions() {
        selectionActionBar.isHidden = !textSelectActive || selectedBoxIndices.isEmpty
        controller?.refreshActions()
    }

    private func makePinQuickBtn(_ title: String, symbol: String, action: @escaping () -> Void) -> NSButton {
        let btn = ActionButton(frame: .zero, onTap: action)
        btn.title = title
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        btn.imagePosition = .imageLeading
        btn.bezelStyle = .recessed
        btn.controlSize = .small
        btn.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        btn.contentTintColor = .labelColor
        btn.setContentCompressionResistancePriority(.required, for: .horizontal)
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.heightAnchor.constraint(equalToConstant: 27).isActive = true
        return btn
    }

    private func selectedOCRText() -> String? {
        guard textSelectActive, !selectedBoxIndices.isEmpty else { return nil }
        var text = ""
        var previousLine: Int?
        for index in selectedBoxIndices.sorted() {
            let region = ocrBoxes[index]
            if let previousLine { text += previousLine == region.line ? region.separator : "\n" }
            text += region.text
            previousLine = region.line
        }
        return text
    }

    func setGeometry(_ geometry: PinGeometry) {
        self.geometry = geometry
        needsDisplay = true
    }

    private func showTextBreakdown() {
        guard let text = selectedOCRText(), let index = selectedBoxIndices.max() else { return }
        dismissTextBreakdown()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.contentViewController = NSHostingController(rootView: PinTextBreakdownView(
            words: PinTextBreakdown(text, byCharacter: false),
            characters: PinTextBreakdown(text, byCharacter: true),
            onClose: { [weak self] in self?.dismissTextBreakdown() },
            onCopy: { [weak self] text in
                self?.copyOCRText(text)
                self?.dismissTextBreakdown()
            },
            onTranslate: { [weak self] text in
                self?.dismissTextBreakdown()
                self?.controller?.translateSelectedText(text)
            }
        ))
        textBreakdown = popover
        popover.show(relativeTo: viewRect(for: ocrBoxes[index]), of: self, preferredEdge: .minY)
    }

    @discardableResult
    func dismissTextBreakdown() -> Bool {
        guard let popover = textBreakdown else { return false }
        textBreakdown = nil
        let wasShown = popover.isShown
        popover.close()
        return wasShown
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

    private enum Manipulation {
        case resize(PinResizeZone)
        case rotate
    }

    private struct Drag {
        let manipulation: Manipulation
        let geometry: PinGeometry
        let center: CGPoint
        let start: CGPoint
    }

    private var activeDrag: Drag?

    private func imagePoint(_ point: CGPoint) -> CGPoint {
        geometry.local(CGPoint(x: point.x - bounds.midX, y: point.y - bounds.midY))
    }

    private func manipulation(at point: CGPoint) -> Manipulation? {
        guard !isThumbnail && !textSelectActive else { return nil }
        let local = imagePoint(point)
        if geometry.isRotationZone(local) { return .rotate }
        return PinResizeZone.hit(at: local, in: geometry.imageRect).map(Manipulation.resize)
    }

    private func acceptsInteraction(at point: CGPoint) -> Bool {
        isThumbnail ? bounds.contains(point)
            : geometry.imageRect.contains(imagePoint(point)) || manipulation(at: point) != nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, acceptsInteraction(at: convert(point, from: superview)) else { return nil }
        return self
    }

    private func updatePointer(at point: CGPoint) {
        if activeDrag == nil { updateHover(acceptsInteraction(at: point)) }
        switch activeDrag?.manipulation ?? manipulation(at: point) {
        case .rotate: PinResizeZone.rotationCursor.set()
        case .resize(let zone): zone.cursor(at: geometry.angle).set()
        case nil: (textSelectActive ? NSCursor.iBeam : .arrow).set()
        }
    }

    private func updateHover(_ hovering: Bool) {
        guard isHovering != hovering else { return }
        isHovering = hovering
        controller?.pinHoverChanged(hovering)
        needsDisplay = true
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
        updatePointer(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        updatePointer(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        guard activeDrag == nil else { return }
        updateHover(false)
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        guard let win = window else { return }
        win.makeKey()
        win.makeFirstResponder(self)
        let pt = convert(event.locationInWindow, from: nil)
        if textSelectActive {
            dragSelectStart = pt
            dragSelectRect = CGRect(origin: pt, size: .zero)
            selectionActionBar.isHidden = true
            controller?.refreshActions()
            dragStartIndex = ocrBoxes.indices.first { viewRect(for: ocrBoxes[$0]).contains(pt) }
            if let hitIdx = dragStartIndex {
                selectedBoxIndices = [hitIdx]
                if event.clickCount == 2 { _ = copySelectedOCRTextIfAny() }
            } else {
                selectedBoxIndices.removeAll()
            }
            needsDisplay = true
            return
        }
        if let manipulation = manipulation(at: pt) {
            let center = CGPoint(x: win.frame.midX, y: win.frame.midY)
            let start = win.convertPoint(toScreen: event.locationInWindow)
            activeDrag = Drag(manipulation: manipulation, geometry: geometry, center: center, start: start)
            updatePointer(at: pt)
            return
        }
        if event.clickCount == 2 {
            controller?.handleDoubleClick()
            return
        }
        if acceptsInteraction(at: pt) { win.performDrag(with: event) }
    }

    override func mouseDragged(with event: NSEvent) {
        if let drag = activeDrag, let win = window {
            let point = win.convertPoint(toScreen: event.locationInWindow)
            switch drag.manipulation {
            case .rotate:
                let start = CGPoint(x: drag.start.x - drag.center.x, y: drag.start.y - drag.center.y)
                let end = CGPoint(x: point.x - drag.center.x, y: point.y - drag.center.y)
                if hypot(end.x, end.y) > 2 {
                    controller?.rotate(to: drag.geometry.rotating(from: start, to: end))
                }
            case .resize(let zone):
                let offset = CGPoint(x: point.x - drag.start.x, y: point.y - drag.start.y)
                let resized = zone.resized(drag.geometry.imageRect, by: drag.geometry.local(offset))
                let shift = drag.geometry.screen(CGPoint(x: resized.midX, y: resized.midY))
                let center = CGPoint(x: drag.center.x + shift.x, y: drag.center.y + shift.y)
                controller?.resize(PinGeometry(size: resized.size, angle: drag.geometry.angle), center: center)
            }
            updatePointer(at: convert(event.locationInWindow, from: nil))
            return
        }
        if textSelectActive, let start = dragSelectStart {
            let pt = convert(event.locationInWindow, from: nil)
            let rect = CoordinateConverter.normalizedRect(from: start, to: pt)
            if let anchor = dragStartIndex {
                let end = ocrBoxes.indices.min { lhs, rhs in
                    selectionDistance(to: viewRect(for: ocrBoxes[lhs]), from: pt)
                        < selectionDistance(to: viewRect(for: ocrBoxes[rhs]), from: pt)
                } ?? anchor
                selectedBoxIndices = Set(min(anchor, end)...max(anchor, end))
                dragSelectRect = nil
            } else {
                dragSelectRect = rect
                selectedBoxIndices = Set(ocrBoxes.indices.filter { viewRect(for: ocrBoxes[$0]).intersects(rect) })
            }
            needsDisplay = true
            return
        }
        super.mouseDragged(with: event)
    }

    private func selectionDistance(to rect: CGRect, from point: CGPoint) -> CGFloat {
        let vertical = max(rect.minY - point.y, point.y - rect.maxY, 0)
        let horizontal = max(rect.minX - point.x, point.x - rect.maxX, 0)
        // Prefer the line under the pointer even when it ends before the pointer.
        return vertical * (bounds.width + 1) + horizontal / max(bounds.width, 1)
    }

    override func mouseUp(with event: NSEvent) {
        if activeDrag != nil {
            activeDrag = nil
            updatePointer(at: convert(event.locationInWindow, from: nil))
            return
        }
        if textSelectActive {
            dragSelectStart = nil
            dragStartIndex = nil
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

        if textSelectActive && (event.keyCode == 36 || event.keyCode == 76) {
            _ = copySelectedOCRTextIfAny()
            return
        }
        if mods.contains(.command) && chars == "a" && textSelectActive {
            selectedBoxIndices = Set(ocrBoxes.indices)
            showSelectionActions()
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
        let imagePath = CGPath(roundedRect: geometry.imageRect,
                               cornerWidth: isThumbnail ? 10 : 4, cornerHeight: isThumbnail ? 10 : 4,
                               transform: nil)
        ctx.saveGState()
        ctx.translateBy(x: bounds.midX, y: bounds.midY)
        ctx.rotate(by: geometry.angle)
        if !isThumbnail && !textSelectActive {
            // A transparent panel receives mouse events only over visible pixels.
            ctx.setFillColor(gray: 0, alpha: 0.012)
            geometry.rotationZones.forEach { ctx.fill($0) }
        }
        ctx.addPath(imagePath)
        ctx.clip()
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: geometry.imageRect)
        ctx.restoreGState()

        // 绘制贴图内沉浸式划词高亮叠加层
        if textSelectActive {
            ctx.setFillColor(NSColor.systemBlue.withAlphaComponent(0.36).cgColor)
            for index in selectedBoxIndices {
                let rect = viewRect(for: ocrBoxes[index])
                let path = CGPath(roundedRect: rect, cornerWidth: 2, cornerHeight: 2, transform: nil)
                ctx.addPath(path)
                ctx.fillPath()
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
            ctx.saveGState()
            ctx.translateBy(x: bounds.midX, y: bounds.midY)
            ctx.rotate(by: geometry.angle)
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth((isHovering || textSelectActive) ? 2.0 : 1.0)
            ctx.addPath(imagePath)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }
}
