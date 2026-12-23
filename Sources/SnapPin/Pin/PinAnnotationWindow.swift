import Foundation
import AppKit
import SnapPinCore

/// 贴图二次标注编辑器：直接在已置顶的贴图上进行全套矢量标注（矩形/椭圆/箭头/画笔/荧光笔/马赛克/聚光灯/文字/序号/标尺），
/// 确认后直接无损合成回原贴图浮窗
@MainActor
final class PinAnnotationWindowController: NSWindowController, NSWindowDelegate {
    private static var active: [ObjectIdentifier: PinAnnotationWindowController] = [:]
    func windowWillClose(_ notification: Notification) { Self.active.removeValue(forKey: ObjectIdentifier(self)) }
    private let sourceCGImage: CGImage
    private let onCommit: (CGImage) -> Void

    init(cgImage: CGImage, anchorFrame: CGRect, items: [AnnotationItem] = [], standalone: Bool = false, original: URL? = nil, onCommit: @escaping (CGImage) -> Void) {
        self.sourceCGImage = cgImage
        self.onCommit = onCommit

        let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchorFrame) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)

        let toolbarReserveH: CGFloat = 136
        let minW: CGFloat = 860
        let contentW = max(min(anchorFrame.width + 24, visible.width * 0.90), minW)
        let contentH = max(min(anchorFrame.height + toolbarReserveH + 24, visible.height * 0.90), 320)

        let originX = min(max(anchorFrame.midX - contentW / 2, visible.minX + 12), visible.maxX - contentW - 12)
        let originY = min(max(anchorFrame.midY - contentH / 2, visible.minY + 12), visible.maxY - contentH - 12)
        let winFrame = NSRect(x: originX, y: originY, width: contentW, height: contentH)

        let panel = NSPanel(
            contentRect: winFrame,
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = L10n.t("Edit Annotations · Changes update the pinned image", zh: "贴图二次标注（完成后将直接更新原贴图）")
        if standalone {
            panel.title = L10n.t("Edit Copy · Drag to move · Double-click to edit text · Delete to remove · Return to copy · Hold ⌥ to draw over", zh: "编辑副本 · 拖动标注，双击改字，Delete 删除，回车复制 · 按住 ⌥ 可叠画")
        }
        panel.level = .floating + 1
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: minW, height: 260)

        super.init(window: panel)

        let editor = PinAnnotationEditorView(
            frame: NSRect(origin: .zero, size: winFrame.size),
            cgImage: cgImage,
            items: items, standalone: standalone,
            onCommit: { [weak self] rendered in
                self?.close()
                onCommit(rendered)
            },
            onCancel: { [weak self] in
                self?.close()
            }
        )
        editor.autoresizingMask = [.width, .height]
        editor.original = original
        panel.delegate = self
        Self.active[ObjectIdentifier(self)] = self
        panel.contentView = editor
        panel.initialFirstResponder = editor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

@MainActor
private final class PinAnnotationEditorView: NSView, NSTextViewDelegate {
    private let sourceCGImage: CGImage
    private let sourceNSImage: NSImage
    private let onCommit: (CGImage) -> Void
    private let onCancel: () -> Void

    private let document: AnnotationDocument
    var original: URL?
    private let standalone: Bool
    private var selected: UUID?
    private var dragOrigin: CGPoint?
    private var hasMoved = false
    private var editing: UUID?
    private var activeTool: AnnotationTool = .arrow
    private var activeColor: RGBAColor = RGBAColor(r: 255, g: 59, b: 48)
    private var toolColors: [AnnotationTool: RGBAColor] = [
        .highlighter: RGBAColor(r: 255, g: 204, b: 0),
        .ruler: RGBAColor(r: 10, g: 132, b: 255)
    ]
    private var activeLineWidth: CGFloat = 3.5
    private var activeIsFilled: Bool = false
    private var activeMosaicStyle: MosaicStyle = .pixelate
    private var draftItem: AnnotationItem?

    private var toolbarView: CaptureToolbarView!
    private var inlineTextView: NSTextView?
    private var inlineTextOrigin: CGPoint = .zero

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(
        frame: NSRect,
        cgImage: CGImage,
        items: [AnnotationItem], standalone: Bool,
        onCommit: @escaping (CGImage) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.sourceCGImage = cgImage
        self.sourceNSImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        self.onCommit = onCommit
        self.document = AnnotationDocument(items: items)
        self.standalone = standalone
        self.onCancel = onCancel
        super.init(frame: frame)
        setupToolbar()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var imageDisplayRect: CGRect {
        let topPad: CGFloat = 12
        let bottomReserve: CGFloat = 138
        let avail = CGRect(
            x: 12,
            y: topPad,
            width: max(bounds.width - 24, 40),
            height: max(bounds.height - topPad - bottomReserve, 40)
        )
        let aspect = CGFloat(sourceCGImage.width) / max(CGFloat(sourceCGImage.height), 1)
        var w = avail.width
        var h = w / aspect
        if h > avail.height {
            h = avail.height
            w = h * aspect
        }
        return CGRect(x: avail.midX - w / 2, y: avail.midY - h / 2, width: w, height: h)
    }

    private var imageToViewScale: CGFloat {
        CGFloat(sourceCGImage.width) / max(imageDisplayRect.width, 1)
    }

    private func setupToolbar() {
        let callbacks = CaptureToolbarView.Callbacks(
            onSelectTool: { [weak self] tool in
                guard let self else { return }
                self.endTextEditing(commit: true)
                self.activeTool = tool
                if let c = self.toolColors[tool] {
                    self.activeColor = c
                    self.toolbarView.setTool(tool, color: c)
                } else {
                    self.toolColors[tool] = self.activeColor
                }
                self.toolbarView.updateNextStepNumber(self.document.nextStepNumber)
                self.layoutToolbar()
            },
            onColorChanged: { [weak self] color in
                guard let self else { return }
                self.activeColor = color
                self.toolColors[self.activeTool] = color
                self.inlineTextView?.textColor = NSColor(cgColor: color.cgColor)
            },
            onLineWidthChanged: { [weak self] w in self?.activeLineWidth = w },
            onFilledChanged: { [weak self] f in self?.activeIsFilled = f },
            onMosaicStyleChanged: { [weak self] s in self?.activeMosaicStyle = s },
            onUndo: { [weak self] in self?.performUndo() },
            onRedo: { [weak self] in self?.performRedo() },
            onOCR: { [weak self] in self?.runOCR() },
            onQRCode: { [weak self] in self?.runQRCode() },
            onBeautify: { [weak self] in
                if let img = self?.exportAnnotatedImage() {
                    BeautifyWindowController.shared.present(cgImage: img)
                }
            },
            onPin: { [weak self] in
                guard let self else { return }
                if self.standalone, let img = self.exportAnnotatedImage() {
                    HistoryManager.shared.record(cgImage: img, source: .pin)
                    PinManager.shared.pin(cgImage: img)
                    self.onCancel()
                } else { self.commitAndClose() }
            },
            onSave: { [weak self] in
                if let img = self?.exportAnnotatedImage() {
                    if CaptureCoordinator.presentSavePanel(for: img, protecting: self?.original), self?.standalone == true {
                        HistoryManager.shared.record(cgImage: img, source: .screenshot)
                    }
                }
            },
            onCancel: { [weak self] in self?.onCancel() },
            onCopy: { [weak self] in self?.commitAndClose() }
        )
        toolbarView = CaptureToolbarView(callbacks: callbacks)
        toolbarView.setTool(.arrow, color: activeColor)
        addSubview(toolbarView)
        layoutToolbar()
    }

    override func layout() {
        super.layout()
        layoutToolbar()
        needsDisplay = true
    }

    private func layoutToolbar() {
        let sz = toolbarView.preferredSize
        let x = max((bounds.width - sz.width) / 2, 8)
        let y = max(bounds.height - sz.height - 8, 8)
        toolbarView.frame = NSRect(origin: CGPoint(x: x, y: y), size: sz)
    }

    private func viewPointToImageLocal(_ pt: CGPoint) -> CGPoint {
        let r = imageDisplayRect
        let scale = imageToViewScale
        return CGPoint(
            x: (pt.x - r.minX) * scale,
            y: (pt.y - r.minY) * scale
        )
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if toolbarView.frame.contains(pt) { return }

        if let tv = inlineTextView {
            if tv.frame.contains(pt) { return }
            endTextEditing(commit: true)
            return
        }

        let r = imageDisplayRect
        guard r.contains(pt) else { return }
        window?.makeFirstResponder(self)
        let local = viewPointToImageLocal(pt)
        selected = nil
        needsDisplay = true
        if !event.modifierFlags.contains(.option),
           let id = document.hitTestTopmost(at: local), let hit = document.item(withID: id) {
            selected = id
            if event.clickCount >= 2, hit.tool == .text {
                beginTextEditing(at: CGPoint(x: r.minX + hit.startPoint.x / imageToViewScale,
                                             y: r.minY + hit.startPoint.y / imageToViewScale))
                editing = id
                inlineTextView?.string = hit.text
                inlineTextView?.selectAll(nil)
            } else {
                dragOrigin = local
                hasMoved = false
            }
            return
        }
        guard activeTool != .select else { return }

        if activeTool == .text {
            beginTextEditing(at: pt)
            return
        }

        let imgPt = viewPointToImageLocal(pt)
        let scaledLineW = activeLineWidth * imageToViewScale
        draftItem = AnnotationItem(
            tool: activeTool,
            color: activeColor,
            lineWidth: scaledLineW,
            isFilled: activeIsFilled,
            startPoint: imgPt,
            endPoint: imgPt,
            points: [imgPt],
            fontSize: (14 + activeLineWidth * 2.2) * imageToViewScale,
            stepNumber: document.nextStepNumber,
            mosaicStyle: activeMosaicStyle
        )
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        if let id = selected, let origin = dragOrigin {
            let pt = viewPointToImageLocal(convert(event.locationInWindow, from: nil))
            if !hasMoved { document.beginMutatingItem(); hasMoved = true }
            document.translateItem(id: id, dx: pt.x - origin.x, dy: pt.y - origin.y)
            dragOrigin = pt
            toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
            needsDisplay = true
            return
        }
        guard var draft = draftItem else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let imgPt = viewPointToImageLocal(pt)
        let isShift = event.modifierFlags.contains(.shift)

        switch draft.tool {
        case .pen, .highlighter:
            draft.points.append(imgPt)
            draft.endPoint = imgPt
        case .rectangle, .ellipse:
            if isShift {
                let rect = CoordinateConverter.normalizedRect(from: draft.startPoint, to: imgPt, square: true)
                draft.endPoint = CGPoint(
                    x: imgPt.x >= draft.startPoint.x ? rect.maxX : rect.minX,
                    y: imgPt.y >= draft.startPoint.y ? rect.maxY : rect.minY
                )
            } else {
                draft.endPoint = imgPt
            }
        case .ruler:
            if isShift {
                let dx = abs(imgPt.x - draft.startPoint.x)
                let dy = abs(imgPt.y - draft.startPoint.y)
                draft.endPoint = dx >= dy ? CGPoint(x: imgPt.x, y: draft.startPoint.y) : CGPoint(x: draft.startPoint.x, y: imgPt.y)
            } else {
                draft.endPoint = imgPt
            }
        default:
            draft.endPoint = imgPt
        }
        draftItem = draft
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        dragOrigin = nil
        guard var draft = draftItem else { return }
        draftItem = nil
        let valid = (draft.tool == .stepNumber) || (draft.tool == .pen || draft.tool == .highlighter)
            || hypot(draft.endPoint.x - draft.startPoint.x, draft.endPoint.y - draft.startPoint.y) >= 3
        if valid {
            if !event.modifierFlags.contains(.option) && (draft.tool == .pen || draft.tool == .highlighter) {
                draft = StrokeSmartSnapper.snapIfAppropriate(draft, textLineRects: []).item
            }
            document.add(draft)
            toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
            toolbarView.updateNextStepNumber(document.nextStepNumber)
        }
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        if inlineTextView != nil {
            super.keyDown(with: event)
            return
        }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = (event.charactersIgnoringModifiers ?? "").lowercased()
        if [51,117].contains(event.keyCode), let id = selected {
            document.remove(id: id)
            selected = nil
            toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
            toolbarView.updateNextStepNumber(document.nextStepNumber)
            needsDisplay = true
            return
        }
        if event.keyCode == 53 { onCancel(); return }
        if event.keyCode == 36 || event.keyCode == 76 { commitAndClose(); return }
        if mods.contains(.command) && chars == "z" {
            if mods.contains(.shift) { performRedo() } else { performUndo() }
            return
        }
        super.keyDown(with: event)
    }

    private func beginTextEditing(at viewPt: CGPoint) {
        endTextEditing(commit: true)
        inlineTextOrigin = viewPointToImageLocal(viewPt)

        let tv = NSTextView(frame: NSRect(x: viewPt.x, y: viewPt.y, width: 180, height: 32))
        tv.isRichText = false
        tv.drawsBackground = true
        tv.backgroundColor = NSColor.black.withAlphaComponent(0.42)
        tv.textColor = NSColor(cgColor: activeColor.cgColor)
        tv.insertionPointColor = .white
        tv.font = NSFont.systemFont(ofSize: 14 + activeLineWidth * 2.2, weight: .medium)
        tv.wantsLayer = true
        tv.layer?.cornerRadius = 5
        tv.layer?.borderWidth = 1
        tv.layer?.borderColor = NSColor.white.withAlphaComponent(0.6).cgColor
        tv.delegate = self
        addSubview(tv)
        window?.makeFirstResponder(tv)
        inlineTextView = tv
    }

    private func endTextEditing(commit: Bool) {
        guard let tv = inlineTextView else { return }
        let content = tv.string.trimmingCharacters(in: .whitespacesAndNewlines)
        tv.removeFromSuperview()
        inlineTextView = nil
        window?.makeFirstResponder(self)

        if let id = editing {
            editing = nil
            if commit {
                if content.isEmpty { document.remove(id: id) }
                else { document.updateText(id: id, text: content) }
                toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
                needsDisplay = true
            }
            return
        }
        if commit && !content.isEmpty {
            let item = AnnotationItem(
                tool: .text,
                color: activeColor,
                lineWidth: activeLineWidth * imageToViewScale,
                startPoint: inlineTextOrigin,
                text: content,
                fontSize: (14 + activeLineWidth * 2.2) * imageToViewScale
            )
            document.add(item)
            toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
            needsDisplay = true
        }
    }

    private func performUndo() {
        document.undo()
        toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
        toolbarView.updateNextStepNumber(document.nextStepNumber)
        needsDisplay = true
    }

    private func performRedo() {
        document.redo()
        toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
        toolbarView.updateNextStepNumber(document.nextStepNumber)
        needsDisplay = true
    }

    private func exportAnnotatedImage() -> CGImage? {
        endTextEditing(commit: true)
        return EditableCapture.render(
            source: sourceCGImage,
            crop: CGRect(x: 0, y: 0, width: sourceCGImage.width, height: sourceCGImage.height),
            scale: 1.0,
            items: document.items
        )
    }

    private func commitAndClose() {
        guard let img = exportAnnotatedImage() else { onCancel(); return }
        onCommit(img)
    }

    private func runOCR() {
        guard let img = exportAnnotatedImage() else { return }
        Task {
            if let res = try? await OCRService.recognizeText(in: img, accurate: true) {
                OCRResultWindowController.shared.present(cgImage: img, result: res, historyItemID: nil)
            }
        }
    }

    private func runQRCode() {
        guard let img = exportAnnotatedImage() else { return }
        BarcodeService.scanAndPresent(cgImage: img)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        NSColor(calibratedWhite: 0.14, alpha: 1).setFill()
        bounds.fill()

        let r = imageDisplayRect
        sourceNSImage.draw(in: r, from: .zero, operation: .copy, fraction: 1.0, respectFlipped: true, hints: nil)

        // 按图像像素比例将标注渲染到预览矩形中
        ctx.saveGState()
        ctx.clip(to: r)
        ctx.translateBy(x: r.minX, y: r.minY)
        let invScale = 1.0 / imageToViewScale
        ctx.scaleBy(x: invScale, y: invScale)
        var all = document.items
        if let d = draftItem { all.append(d) }
        AnnotationRenderer.render(
            items: all,
            in: ctx,
            sourceImage: sourceCGImage,
            imageScale: 1.0,
            canvasBounds: CGRect(x: 0, y: 0, width: sourceCGImage.width, height: sourceCGImage.height)
        )
        if let id = selected, let item = document.item(withID: id) {
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(imageToViewScale)
            ctx.setLineDash(phase: 0, lengths: [4 * imageToViewScale, 3 * imageToViewScale])
            ctx.stroke(item.boundingRect.insetBy(dx: -3, dy: -3))
        }
        ctx.restoreGState()
    }
}
