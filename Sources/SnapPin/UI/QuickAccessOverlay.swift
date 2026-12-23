import Foundation
import AppKit
import SnapPinCore

/// CleanShot X 风格的左下角 5 秒紧凑快捷悬浮卡片（Quick Access Overlay）：
/// - 精巧尺寸（236 × 146），深色毛玻璃 + 细高光边框，悬浮 5 秒（鼠标移入暂停，移出渐隐）
/// - 直接按住缩略图可拖进微信 / 飞书 / 浏览器上传框
/// - 底部单行精致图标栏（贴图 / 标注 / 翻译 / OCR / 保存），右上角悬浮关闭圆钮，零冗余占位
@MainActor
final class QuickAccessOverlayController {
    static let shared = QuickAccessOverlayController()

    private var panel: NSPanel?
    private var dismissWorkItem: DispatchWorkItem?
    private var currentCGImage: CGImage?
    private var currentFileURL: URL?
    private var ownsTempFile: Bool = false

    var activeWindowNumber: Int? {
        guard let p = panel, p.isVisible else { return nil }
        return p.windowNumber
    }

    private init() {}

    func present(cgImage: CGImage, existingFileURL: URL? = nil) {
        guard AppSettings.shared.showQuickAccessOverlay else { return }
        dismiss(cleanupFile: true)

        let targetFileURL: URL
        if let existingFileURL {
            targetFileURL = existingFileURL
            ownsTempFile = false
        } else {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd_HHmmss"
            let tmpURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("SnapPin_\(formatter.string(from: Date())).png")
            targetFileURL = tmpURL
            ownsTempFile = true
            Task.detached(priority: .utility) {
                _ = HistoryManager.writePNG(cgImage: cgImage, to: tmpURL)
            }
        }

        currentCGImage = cgImage
        currentFileURL = targetFileURL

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
                if hovering {
                    self?.dismissWorkItem?.cancel()
                } else {
                    self?.scheduleAutoDismiss(after: 2.2)
                }
            },
            onPin: { [weak self] in
                guard let img = self?.currentCGImage else { return }
                self?.dismiss(cleanupFile: false)
                PinManager.shared.pin(cgImage: img)
                SoundFeedback.play(.pin)
            },
            onAnnotate: { [weak self] in
                guard let img = self?.currentCGImage else { return }
                self?.dismiss(cleanupFile: false)
                let pin = PinManager.shared.pin(cgImage: img)
                pin.openAnnotationEditor()
            },
            onTranslate: { [weak self] in
                guard let img = self?.currentCGImage else { return }
                self?.dismiss(cleanupFile: false)
                TranslateResultWindowController.shared.translateImage(img)
            },
            onOCR: { [weak self] in
                guard let img = self?.currentCGImage else { return }
                self?.dismiss(cleanupFile: false)
                Task {
                    if let res = try? await OCRService.recognizeText(in: img, accurate: true) {
                        OCRResultWindowController.shared.present(cgImage: img, result: res, historyItemID: nil)
                    }
                }
            },
            onSave: { [weak self] in
                guard let img = self?.currentCGImage else { return }
                self?.dismiss(cleanupFile: false)
                CaptureCoordinator.presentSavePanel(for: img)
            },
            onClose: { [weak self] in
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
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            p.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                self?.dismiss(cleanupFile: false)
            }
        })
    }

    func dismiss(cleanupFile: Bool) {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
        currentCGImage = nil
        if cleanupFile && ownsTempFile, let url = currentFileURL {
            try? FileManager.default.removeItem(at: url)
        }
        currentFileURL = nil
        ownsTempFile = false
    }
}

@MainActor
private final class QuickAccessCardView: NSVisualEffectView {
    private let onHoverChanged: (Bool) -> Void
    private var trackingArea: NSTrackingArea?

    init(
        frame: NSRect,
        cgImage: CGImage,
        fileURL: URL,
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

private final class DraggableThumbnailView: NSView, NSDraggingSource {
    private let nsImage: NSImage
    private let fileURL: URL

    init(cgImage: CGImage, fileURL: URL) {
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

    override func mouseDragged(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: fileURL as NSURL)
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
