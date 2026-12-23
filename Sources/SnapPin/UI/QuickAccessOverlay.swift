import Foundation
import AppKit
import SnapPinCore
import UniformTypeIdentifiers
import ImageIO

/// CleanShot X 风格的左下角 5 秒紧凑快捷悬浮卡片（Quick Access Overlay）：
/// - 精巧尺寸（236 × 146），深色毛玻璃 + 细高光边框，悬浮 5 秒（鼠标移入暂停，移出渐隐）
/// - 直接按住缩略图可拖进微信 / 飞书 / 浏览器上传框
/// - 底部单行精致图标栏（贴图 / 标注 / 翻译 / OCR / 保存），右上角悬浮关闭圆钮，零冗余占位
@MainActor
final class QuickAccessOverlayController {
    static let shared = QuickAccessOverlayController()

    private var panel: NSPanel?
    private var dismissWorkItem: DispatchWorkItem?
    private var cardID = UUID()
    private var fadeID: UUID?
    var activeWindowNumber: Int? {
        guard let p = panel, p.isVisible else { return nil }
        return p.windowNumber
    }

    private init() {}

    func present(cgImage: CGImage, existingFileURL: URL? = nil) {
        guard AppSettings.shared.showQuickAccessOverlay else { return }
        dismiss(cleanupFile: true)

        let targetFileURL = CapturePrivacy.isPrivate(cgImage) ? nil : existingFileURL
        let id = UUID()
        cardID = id

        let cardW: CGFloat = 236
        let cardH: CGFloat = 146
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        let sf = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let targetFrame = NSRect(x: sf.minX + 16, y: sf.minY + 16, width: cardW, height: cardH)
        let startFrame = NSRect(x: sf.minX - 20, y: sf.minY + 16, width: cardW, height: cardH)

        let p = NSPanel(
            contentRect: startFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .floating + 1
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let cardView = QuickAccessCardView(
            frame: NSRect(origin: .zero, size: targetFrame.size),
            cgImage: cgImage,
            fileURL: targetFileURL,
            onHoverChanged: { [weak self] hovering in
                guard self?.cardID == id else { return }
                if hovering {
                    self?.dismissWorkItem?.cancel()
                    if self?.fadeID != nil {
                        self?.fadeID = nil
                        self?.panel?.animator().alphaValue = 1
                    }
                } else {
                    self?.scheduleAutoDismiss(after: 2.2)
                }
            },
            onPin: { [weak self] in
                guard self?.cardID == id else { return }
                let img = cgImage
                self?.dismiss(cleanupFile: false)
                PinManager.shared.pin(cgImage: img)
                SoundFeedback.play(.pin)
            },
            onAnnotate: { [weak self] in
                guard self?.cardID == id else { return }
                let img = cgImage
                self?.dismiss(cleanupFile: false)
                let pin = PinManager.shared.pin(cgImage: img)
                pin.openAnnotationEditor()
            },
            onTranslate: { [weak self] in
                guard self?.cardID == id else { return }
                let img = cgImage
                self?.dismiss(cleanupFile: false)
                TranslateResultWindowController.shared.translateImage(img)
            },
            onOCR: { [weak self] in
                guard self?.cardID == id else { return }
                let img = cgImage
                self?.dismiss(cleanupFile: false)
                Task {
                    if let res = try? await OCRService.recognizeText(in: img, accurate: true) {
                        OCRResultWindowController.shared.present(cgImage: img, result: res, historyItemID: nil)
                    }
                }
            },
            onSave: { [weak self] in
                guard self?.cardID == id else { return }
                let img = cgImage
                self?.dismiss(cleanupFile: false)
                CaptureCoordinator.presentSavePanel(for: img)
            },
            onClose: { [weak self] in
                guard self?.cardID == id else { return }
                self?.dismiss(cleanupFile: true)
            }
        )

        p.contentView = cardView
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            p.animator().alphaValue = 1
            p.animator().setFrame(targetFrame, display: true)
        }
        panel = p
        scheduleAutoDismiss(after: 5.0)
    }

    private func scheduleAutoDismiss(after seconds: TimeInterval) {
        dismissWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.fadeOutAndDismiss()
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func fadeOutAndDismiss() {
        guard let p = panel else { return }
        let id = cardID, transition = UUID()
        fadeID = transition
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            p.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard self?.cardID == id, self?.fadeID == transition else { return }
                self?.dismiss(cleanupFile: false)
            }
        })
    }

    func dismiss(cleanupFile: Bool) {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        cardID = UUID()
        fadeID = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }
}

@MainActor
private final class QuickAccessCardView: NSVisualEffectView {
    private let onHoverChanged: (Bool) -> Void
    private var trackingArea: NSTrackingArea?

    init(
        frame: NSRect,
        cgImage: CGImage,
        fileURL: URL?,
        onHoverChanged: @escaping (Bool) -> Void,
        onPin: @escaping () -> Void,
        onAnnotate: @escaping () -> Void,
        onTranslate: @escaping () -> Void,
        onOCR: @escaping () -> Void,
        onSave: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.onHoverChanged = onHoverChanged
        super.init(frame: frame)

        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        layer?.borderWidth = 0.9
        layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
        appearance = NSAppearance(named: .darkAqua)

        let thumbContainer = NSView()
        thumbContainer.translatesAutoresizingMaskIntoConstraints = false

        let dragThumb = DraggableThumbnailView(cgImage: cgImage, fileURL: fileURL)
        dragThumb.translatesAutoresizingMaskIntoConstraints = false
        thumbContainer.addSubview(dragThumb)

        // 左下角微型「已复制」角标
        let badge = NSTextField(labelWithString: "已复制 · 可拖出")
        badge.font = NSFont.systemFont(ofSize: 9.5, weight: .medium)
        badge.textColor = NSColor.white.withAlphaComponent(0.92)
        badge.wantsLayer = true
        badge.drawsBackground = true
        badge.backgroundColor = NSColor.black.withAlphaComponent(0.62)
        badge.layer?.cornerRadius = 5
        badge.layer?.masksToBounds = true
        badge.alignment = .center
        badge.translatesAutoresizingMaskIntoConstraints = false
        thumbContainer.addSubview(badge)

        // 右上角悬浮关闭圆钮（不占底栏空间）
        let closeBtn = makeIconPill(symbol: "xmark", tooltip: "关闭", tint: .white, bg: NSColor.black.withAlphaComponent(0.58), size: 20, symbolSize: 9.5, action: onClose)
        closeBtn.layer?.cornerRadius = 10
        thumbContainer.addSubview(closeBtn)

        NSLayoutConstraint.activate([
            dragThumb.leadingAnchor.constraint(equalTo: thumbContainer.leadingAnchor),
            dragThumb.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor),
            dragThumb.topAnchor.constraint(equalTo: thumbContainer.topAnchor),
            dragThumb.bottomAnchor.constraint(equalTo: thumbContainer.bottomAnchor),
            badge.leadingAnchor.constraint(equalTo: thumbContainer.leadingAnchor, constant: 6),
            badge.bottomAnchor.constraint(equalTo: thumbContainer.bottomAnchor, constant: -6),
            badge.widthAnchor.constraint(greaterThanOrEqualToConstant: 74),
            badge.heightAnchor.constraint(equalToConstant: 16),
            closeBtn.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor, constant: -5),
            closeBtn.topAnchor.constraint(equalTo: thumbContainer.topAnchor, constant: 5)
        ])

        // 底部精致图标操作条（5 个高频图标，悬停显示中文说明）
        let pinBtn = makeIconPill(symbol: "pin.fill", tooltip: "固定到桌面（贴图）", tint: .white, bg: NSColor.systemOrange.withAlphaComponent(0.88), size: 30, symbolSize: 12.5, action: onPin)
        let annotateBtn = makeIconPill(symbol: "pencil.tip.crop.circle", tooltip: "标注编辑", tint: .white, bg: NSColor.white.withAlphaComponent(0.11), size: 30, symbolSize: 13.5, action: onAnnotate)
        let translateBtn = makeIconPill(symbol: "translate", tooltip: "极速翻译", tint: .white, bg: SnapPinTheme.accentNS.withAlphaComponent(0.85), size: 30, symbolSize: 12.5, action: onTranslate)
        let ocrBtn = ActionButton(frame: .zero, onTap: onOCR)
        ocrBtn.isBordered = false
        ocrBtn.wantsLayer = true
        ocrBtn.layer?.cornerRadius = 7
        ocrBtn.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.11).cgColor
        ocrBtn.toolTip = "OCR 离线识字"
        ocrBtn.attributedTitle = NSAttributedString(
            string: "OCR",
            attributes: [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .bold),
                .foregroundColor: NSColor.systemCyan
            ]
        )
        ocrBtn.translatesAutoresizingMaskIntoConstraints = false
        ocrBtn.heightAnchor.constraint(equalToConstant: 29).isActive = true
        let saveBtn = makeIconPill(symbol: "square.and.arrow.down", tooltip: "保存到文件", tint: .white, bg: NSColor.white.withAlphaComponent(0.11), size: 30, symbolSize: 12.5, action: onSave)

        let actionBar = NSStackView(views: [pinBtn, annotateBtn, translateBtn, ocrBtn, saveBtn])
        actionBar.orientation = .horizontal
        actionBar.distribution = .fillEqually
        actionBar.spacing = 6
        actionBar.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [thumbContainer, actionBar])
        stack.orientation = .vertical
        stack.spacing = 7
        stack.edgeInsets = NSEdgeInsets(top: 7, left: 7, bottom: 7, right: 7)
        stack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            thumbContainer.widthAnchor.constraint(equalToConstant: frame.width - 14),
            thumbContainer.heightAnchor.constraint(equalToConstant: 96),
            actionBar.widthAnchor.constraint(equalToConstant: frame.width - 14),
            actionBar.heightAnchor.constraint(equalToConstant: 29)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func makeIconPill(
        symbol: String,
        tooltip: String,
        tint: NSColor,
        bg: NSColor,
        size: CGFloat,
        symbolSize: CGFloat,
        action: @escaping () -> Void
    ) -> NSButton {
        let btn = ActionButton(frame: .zero, onTap: action)
        btn.title = ""
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 7
        btn.layer?.backgroundColor = bg.cgColor
        btn.toolTip = tooltip
        let cfg = NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .semibold)
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?.withSymbolConfiguration(cfg)
        btn.image = img
        btn.contentTintColor = tint
        btn.translatesAutoresizingMaskIntoConstraints = false
        if size <= 22 {
            btn.widthAnchor.constraint(equalToConstant: size).isActive = true
            btn.heightAnchor.constraint(equalToConstant: size).isActive = true
        } else {
            btn.heightAnchor.constraint(equalToConstant: 29).isActive = true
        }
        return btn
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { onHoverChanged(true) }
    override func mouseExited(with event: NSEvent) { onHoverChanged(false) }
}

/// One item offers both PNG bytes and a file promise. Neither representation
/// depends on the lifetime of the floating panel or the history write queue.
final class ScreenshotPromise: NSFilePromiseProvider, NSFilePromiseProviderDelegate {
    private let image: CGImage
    private let filename = "PeekatShot-\(UUID().uuidString).png"
    private static let writes: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 2
        return queue
    }()

    init(image: CGImage) {
        self.image = image
        super.init()
        fileType = UTType.png.identifier
        delegate = self
    }

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        let types = super.writableTypes(for: pasteboard)
        return types.contains(.png) ? types : types + [.png]
    }

    override func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        type == .png ? .promised : super.writingOptions(forType: type, pasteboard: pasteboard)
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        if type == .png { return try? pngData() }
        return super.pasteboardPropertyList(forType: type)
    }

    private func pngData() throws -> Data {
        let data = NSMutableData()
        guard let sink = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(sink, image, nil)
        guard CGImageDestinationFinalize(sink) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        filename
    }

    func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue { Self.writes }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                             completionHandler: @escaping (Error?) -> Void) {
        do {
            try pngData().write(to: url, options: .withoutOverwriting)
            completionHandler(nil)
        } catch { completionHandler(error) }
    }
}

private final class DraggableThumbnailView: NSView, NSDraggingSource {
    private let nsImage: NSImage
    private let sourceImage: CGImage
    private var dragging = false
    private let fileURL: URL?

    init(cgImage: CGImage, fileURL: URL?) {
        sourceImage = cgImage
        self.nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        self.fileURL = fileURL
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.36).cgColor
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragging else { return }
        dragging = true
        // Only published, atomically completed files are offered as URLs.
        // Immediate drags and private captures use the in-memory image.
        let writer: NSPasteboardWriting
        if let fileURL, FileManager.default.isReadableFile(atPath: fileURL.path) {
            writer = fileURL as NSURL
        } else {
            writer = ScreenshotPromise(image: sourceImage)
        }
        let item = NSDraggingItem(pasteboardWriter: writer)
        let dragSize = NSSize(width: min(bounds.width, 150), height: min(bounds.height, 92))
        let dragImg = NSImage(size: dragSize)
        dragImg.lockFocus()
        nsImage.draw(in: NSRect(origin: .zero, size: dragSize), from: .zero, operation: .copy, fraction: 0.92)
        dragImg.unlockFocus()

        item.setDraggingFrame(NSRect(origin: .zero, size: dragSize), contents: dragImg)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func draw(_ dirtyRect: NSRect) {
        let aspect = nsImage.size.width / max(nsImage.size.height, 1)
        var w = bounds.width - 6
        var h = w / aspect
        if h > bounds.height - 6 {
            h = bounds.height - 6
            w = h * aspect
        }
        let target = NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
        nsImage.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1.0)
    }
}
