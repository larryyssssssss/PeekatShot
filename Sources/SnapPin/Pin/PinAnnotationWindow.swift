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

        let panel = EscapePanel(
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
        panel.acceptsMouseMovedEvents = true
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
        panel.onEscape = { [weak editor] in editor?.handleEscape() }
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
    private var markerResize: (band: CGRect, handle: MarkerHandle)?
    private var hasMoved = false
    private var annotationResize: (item: AnnotationItem, handle: AnnotationHandle)?
    private var editing: UUID?
    private var activeTool: AnnotationTool = .arrow
    private var activeColor = AnnotationTool.defaultColor
    private var activeTextBackground: RGBAColor?
    private var toolColors: [AnnotationTool: RGBAColor] = [:]
    private var toolWidths: [AnnotationTool: CGFloat] = [:]
    private var activeLineWidth: CGFloat { toolWidths[activeTool] ?? activeTool.defaultWidth }
    private var eraserStroke: AnnotationErasure?
    private var eraserLocation: CGPoint?
    private var activeIsFilled: Bool = false
    private var activeBadgeBorderHidden = false
    private var activeBadgeBorderColor: RGBAColor?
    private var activeMosaicStyle: MosaicStyle = .pixelate
    private var draftItem: AnnotationItem?
    private var textLineRects: [CGRect]?
    private var textLineScanStarted = false

    private var toolbarView: CaptureToolbarView!
    private var inlineTextView: NSTextView?
    private var inlineTextOrigin: CGPoint = .zero
    private var trackingArea: NSTrackingArea?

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
        scanTextLinesIfNeeded()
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

    private var imageBounds: CGRect {
        CGRect(x: 0, y: 0, width: sourceCGImage.width, height: sourceCGImage.height)
    }

    private func scanTextLinesIfNeeded() {
        guard !textLineScanStarted else { return }
        textLineScanStarted = true
        textLineRects = nil
        let source = sourceCGImage
        let bounds = imageBounds
        Task { [weak self] in
            let result = try? await OCRService.annotationTextLineRects(in: source)
            guard let self else { return }
            let rects = (result ?? []).map { rect in
                CGRect(x: rect.minX * bounds.width, y: rect.minY * bounds.height,
                       width: rect.width * bounds.width, height: rect.height * bounds.height)
            }
            self.textLineScanStarted = result != nil
            self.textLineRects = rects
            self.document.resolvePendingPenStrokes(textRows: rects)
            self.needsDisplay = true
        }
    }

    private func selectTool(_ tool: AnnotationTool) {
        endTextEditing(commit: true)
        selected = nil
        activeTool = tool
        activeColor = toolColors[tool] ?? tool.initialColor
        if tool == .pen || tool == .highlighter { scanTextLinesIfNeeded() }
        refreshAnnotationToolbar()
        needsDisplay = true
    }

    private func refreshAnnotationToolbar() {
        if let id = selected, let item = document.item(withID: id) {
            toolbarView.showSelection(item, scale: imageToViewScale)
        } else {
            toolbarView.setTool(activeTool, color: activeColor, width: activeLineWidth,
                                filled: activeTool == .stepNumber ? activeBadgeBorderHidden : activeIsFilled,
                                style: activeMosaicStyle, borderColor: activeBadgeBorderColor,
                                textBackground: activeTextBackground)
        }
        toolbarView.updateNextStepNumber(document.nextStepNumber)
        layoutToolbar()
    }

    @discardableResult
    private func editSelected(_ mutation: (inout AnnotationItem) -> Void) -> Bool {
        guard let id = selected, document.item(withID: id) != nil else { return false }
        document.editItem(id: id, mutation)
        toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
        needsDisplay = true
        return true
    }

    private func setupToolbar() {
        let callbacks = CaptureToolbarView.Callbacks(
            onSelectTool: { [weak self] in self?.selectTool($0) },
            onColorChanged: { [weak self] color in
                guard let self else { return }
                if !self.editSelected({
                    $0.color = color
                    if $0.tool == .spotlight, $0.spotlightOutlineWidth == nil { $0.spotlightOutlineWidth = 1.5 }
                }) {
                    self.activeColor = color
                    self.toolColors[self.activeTool] = color
                }
                if let editor = self.inlineTextView, let textColor = NSColor(cgColor: color.cgColor) {
                    editor.textColor = textColor
                    editor.insertionPointColor = textColor
                }
            },
            onTextBackgroundChanged: { [weak self] color in
                guard let self else { return }
                if !self.editSelected({ $0.textBackgroundColor = color }) {
                    self.activeTextBackground = color
                }
                self.inlineTextView?.backgroundColor = color.flatMap { NSColor(cgColor: $0.cgColor) } ?? .clear
            },
            onBadgeBorderColorChanged: { [weak self] color in
                guard let self else { return }
                if !self.editSelected({ $0.stepBorderColor = color }) { self.activeBadgeBorderColor = color }
            },
            onLineWidthChanged: { [weak self] width in
                guard let self else { return }
                if !self.editSelected({ $0.applyWidth(width, viewScale: self.imageToViewScale) }) {
                    self.toolWidths[self.activeTool] = width
                }
                self.inlineTextView?.font = .systemFont(ofSize: 14 + width * 2.2, weight: .medium)
                self.needsDisplay = true
            },
            onFilledChanged: { [weak self] filled in
                guard let self else { return }
                if !self.editSelected({
                    if $0.tool == .stepNumber { $0.stepBorderHidden = filled }
                    else { $0.isFilled = filled }
                }) {
                    if self.activeTool == .stepNumber { self.activeBadgeBorderHidden = filled }
                    else { self.activeIsFilled = filled }
                }
            },
            onMosaicStyleChanged: { [weak self] style in
                guard let self else { return }
                if !self.editSelected({ $0.mosaicStyle = style }) { self.activeMosaicStyle = style }
            },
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
                if self.standalone, let img = self.exportAnnotatedImage(keepLiveAnnotations: true) {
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
        toolbarView.setTool(.arrow, color: activeColor, width: activeLineWidth)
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
        if toolbarView.hitTest(pt) != nil { return }

        if let tv = inlineTextView {
            if tv.frame.contains(pt) { return }
            endTextEditing(commit: true)
            return
        }

        let r = imageDisplayRect
        guard r.contains(pt) else { return }
        window?.makeFirstResponder(self)
        let local = viewPointToImageLocal(pt)
        if activeTool == .eraser {
            eraserStroke = AnnotationErasure(at: local, radius: activeLineWidth * imageToViewScale / 2)
            eraserLocation = local
            needsDisplay = true
            return
        }
        let canSelect = !event.modifierFlags.contains(.option)
        if canSelect, let id = selected, let item = document.item(withID: id) {
            if let band = item.horizontalMarker {
                if let handle = MarkerHandle.hit(at: local, band: band, scale: imageToViewScale) {
                    handle.cursor.set()
                    markerResize = (band, handle)
                    dragOrigin = local
                    hasMoved = false
                    return
                }
            } else if let handle = AnnotationHandle.hit(at: local, item: item, scale: imageToViewScale) {
                handle.cursor.set()
                annotationResize = (item, handle)
                dragOrigin = local
                hasMoved = false
                return
            }
        }
        if canSelect, let hit = document.movableItem(at: local, selectedID: selected, scale: imageToViewScale) {
            selected = hit.id
            refreshAnnotationToolbar()
            if event.clickCount >= 2, hit.tool == .text {
                beginTextEditing(at: CGPoint(x: r.minX + hit.startPoint.x / imageToViewScale,
                                             y: r.minY + hit.startPoint.y / imageToViewScale), item: hit)
            } else {
                NSCursor.openHand.set()
                dragOrigin = local
                hasMoved = false
            }
            needsDisplay = true
            return
        }
        if selected != nil {
            selected = nil
            refreshAnnotationToolbar()
            needsDisplay = true
        }
        guard activeTool != .select else { return }

        if activeTool == .text {
            beginTextEditing(at: pt)
            return
        }

        let imgPt = viewPointToImageLocal(pt)
        let scaledLineW = activeLineWidth * imageToViewScale
        var item = AnnotationItem(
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
        if activeTool == .stepNumber {
            item.stepRadius = activeLineWidth * imageToViewScale
            item.stepBorderHidden = activeBadgeBorderHidden
            item.stepBorderColor = activeBadgeBorderColor
        }
        if activeTool == .spotlight { item.spotlightOutlineWidth = scaledLineW }
        if activeTool == .highlighter { item.highlighterHeight = activeLineWidth * imageToViewScale }
        if activeTool == .mosaic { item.mosaicPatternSize = activeLineWidth * imageToViewScale }
        draftItem = item
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if activeTool == .eraser {
            eraserLocation = viewPointToImageLocal(point)
            needsDisplay = true
        }
        updateCursor(at: point, options: event.modifierFlags)
    }

    override func flagsChanged(with event: NSEvent) {
        guard dragOrigin == nil, draftItem == nil, eraserStroke == nil, let window else { return }
        updateCursor(at: convert(window.mouseLocationOutsideOfEventStream, from: nil), options: event.modifierFlags)
    }

    private func updateCursor(at point: CGPoint, options: NSEvent.ModifierFlags = []) {
        guard toolbarView.hitTest(point) == nil else { NSCursor.arrow.set(); return }
        if inlineTextView?.frame.contains(point) == true {
            NSCursor.iBeam.set()
            return
        }
        guard imageDisplayRect.contains(point) else { NSCursor.arrow.set(); return }
        if activeTool != .eraser && !options.contains(.option) {
            let local = viewPointToImageLocal(point)
            let scale = imageToViewScale
            if let selected, let item = document.item(withID: selected) {
                if let band = item.horizontalMarker {
                    if let handle = MarkerHandle.hit(at: local, band: band, scale: scale) {
                        handle.cursor.set()
                        return
                    }
                } else if let handle = AnnotationHandle.hit(at: local, item: item, scale: scale) {
                    handle.cursor.set()
                    return
                }
            }
            if document.movableItem(at: local, selectedID: selected, scale: scale) != nil {
                NSCursor.openHand.set()
                return
            }
        }
        switch activeTool {
        case .select: NSCursor.arrow.set()
        case .text: NSCursor.iBeam.set()
        default: NSCursor.crosshair.set()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseMoved],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseDragged(with event: NSEvent) {
        if eraserStroke != nil {
            let point = viewPointToImageLocal(convert(event.locationInWindow, from: nil))
            let clamped = CGPoint(x: min(max(point.x, 0), imageBounds.maxX), y: min(max(point.y, 0), imageBounds.maxY))
            if eraserStroke?.points.last != clamped { eraserStroke?.points.append(clamped) }
            eraserLocation = clamped
            needsDisplay = true
            return
        }
        if let id = selected, let origin = dragOrigin {
            let pt = viewPointToImageLocal(convert(event.locationInWindow, from: nil))
            if !hasMoved { document.beginMutatingItem(); hasMoved = true }
            let delta = CGPoint(x: pt.x - origin.x, y: pt.y - origin.y)
            if let resize = annotationResize {
                let item = resize.handle.resize(resize.item, by: delta, scale: imageToViewScale)
                document.updateItem(id: id) { $0 = item }
            } else if let resize = markerResize {
                let band = resize.handle.resize(resize.band, by: delta, inside: imageBounds)
                document.updateItem(id: id) { $0.setHorizontalMarker(band) }
            } else {
                NSCursor.closedHand.set()
                document.translateItem(id: id, dx: delta.x, dy: delta.y)
                dragOrigin = pt
            }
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
        defer { updateCursor(at: convert(event.locationInWindow, from: nil), options: event.modifierFlags) }
        dragOrigin = nil
        markerResize = nil
        annotationResize = nil
        if hasMoved { refreshAnnotationToolbar() }
        hasMoved = false
        if let eraserStroke {
            document.erase(eraserStroke)
            self.eraserStroke = nil
            toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
            needsDisplay = true
            return
        }
        guard var draft = draftItem else { return }
        if draft.tool == .pen || draft.tool == .highlighter {
            let end = viewPointToImageLocal(convert(event.locationInWindow, from: nil))
            if end != draft.points.last {
                draft.points.append(end)
                draft.endPoint = end
            }
        }
        draftItem = nil
        let valid = (draft.tool == .stepNumber) || (draft.tool == .pen || draft.tool == .highlighter)
            || hypot(draft.endPoint.x - draft.startPoint.x, draft.endPoint.y - draft.startPoint.y) >= 3
        if valid {
            if draft.tool == .highlighter {
                let marks = event.modifierFlags.contains(.option) ? [draft] :
                    StrokeSmartSnapper.snapHighlighter(draft, textLineRects: textLineRects ?? [],
                        heightScale: activeLineWidth / AnnotationTool.highlighter.defaultWidth)
                document.addOrMergeSameColorHighlighters(marks.map { mark in
                    guard let band = mark.horizontalMarker else { return mark }
                    var fitted = mark
                    fitted.setHorizontalMarker(CoordinateConverter.clampRect(band, inside: imageBounds))
                    return fitted
                })
            } else if draft.tool == .pen && !event.modifierFlags.contains(.option) {
                document.addPenStroke(draft, textRows: textLineRects)
            } else {
                document.add(draft)
            }
            toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
            toolbarView.updateNextStepNumber(document.nextStepNumber)
        }
        needsDisplay = true
    }

    func cancelTransientInteraction() -> Bool {
        if toolbarView.dismissMosaicPicker() { return true }
        guard inlineTextView != nil else { return false }
        endTextEditing(commit: false)
        return true
    }

    func handleEscape() {
        if !cancelTransientInteraction() { onCancel() }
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
            refreshAnnotationToolbar()
            toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
            toolbarView.updateNextStepNumber(document.nextStepNumber)
            needsDisplay = true
            return
        }
        if mods.isEmpty && chars == "e" { selectTool(activeTool == .eraser ? .select : .eraser); return }
        if event.keyCode == 36 || event.keyCode == 76 { commitAndClose(); return }
        if mods.contains(.command) && chars == "z" {
            if mods.contains(.shift) { performRedo() } else { performUndo() }
            return
        }
        super.keyDown(with: event)
    }

    private func beginTextEditing(at viewPt: CGPoint, item: AnnotationItem? = nil) {
        endTextEditing(commit: true)
        editing = item?.id
        inlineTextOrigin = viewPointToImageLocal(viewPt)

        let tv = InlineAnnotationTextView(frame: NSRect(x: viewPt.x, y: viewPt.y, width: 180, height: 32))
        tv.isRichText = false
        tv.drawsBackground = true
        let background = item == nil ? activeTextBackground : item?.textBackgroundColor
        tv.backgroundColor = background.flatMap { NSColor(cgColor: $0.cgColor) } ?? .clear
        tv.textColor = NSColor(cgColor: (item?.color ?? activeColor).cgColor)
        tv.insertionPointColor = tv.textColor ?? .white
        tv.font = NSFont.systemFont(ofSize: item.map { $0.fontSize / imageToViewScale } ?? (14 + activeLineWidth * 2.2), weight: .medium)
        tv.string = item?.text ?? ""
        tv.wantsLayer = true
        tv.layer?.cornerRadius = 5
        tv.layer?.borderWidth = 1
        tv.layer?.borderColor = NSColor.white.withAlphaComponent(0.6).cgColor
        tv.delegate = self
        tv.onCommit = { [weak self] in self?.endTextEditing(commit: true) }
        tv.onCancel = { [weak self] in self?.endTextEditing(commit: false) }
        addSubview(tv)
        window?.makeFirstResponder(tv)
        inlineTextView = tv
        needsDisplay = true
        if item != nil { tv.selectAll(nil) }
    }

    private func endTextEditing(commit: Bool) {
        guard let tv = inlineTextView else { return }
        let content = tv.string.trimmingCharacters(in: .whitespacesAndNewlines)
        tv.removeFromSuperview()
        inlineTextView = nil
        window?.makeFirstResponder(self)
        needsDisplay = true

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
                fontSize: (14 + activeLineWidth * 2.2) * imageToViewScale,
                textBackgroundColor: activeTextBackground
            )
            document.add(item)
            toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
            needsDisplay = true
        }
    }

    private func performUndo() {
        document.undo()
        refreshAnnotationToolbar()
        toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
        toolbarView.updateNextStepNumber(document.nextStepNumber)
        needsDisplay = true
    }

    private func performRedo() {
        document.redo()
        refreshAnnotationToolbar()
        toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
        toolbarView.updateNextStepNumber(document.nextStepNumber)
        needsDisplay = true
    }

    private func exportAnnotatedImage(keepLiveAnnotations: Bool = false) -> CGImage? {
        endTextEditing(commit: true)
        return EditableCapture.render(
            source: sourceCGImage,
            crop: imageBounds,
            scale: 1.0,
            items: document.items,
            keepLiveAnnotations: keepLiveAnnotations
        )
    }

    private func commitAndClose() {
        guard let img = exportAnnotatedImage(keepLiveAnnotations: !standalone) else { onCancel(); return }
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
        var all = eraserStroke.map(document.previewErasing) ?? document.items
        if let editing { all.removeAll { $0.id == editing } }
        if let d = draftItem { all.append(d) }
        AnnotationRenderer.render(
            items: all,
            in: ctx,
            sourceImage: sourceCGImage,
            imageScale: 1.0,
            canvasBounds: CGRect(x: 0, y: 0, width: sourceCGImage.width, height: sourceCGImage.height)
        )
        if let id = selected, id != editing, let item = document.item(withID: id) {
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(imageToViewScale)
            ctx.setLineDash(phase: 0, lengths: [4 * imageToViewScale, 3 * imageToViewScale])
            ctx.stroke(item.selectionFrame(scale: imageToViewScale))
            if let band = item.horizontalMarker {
                MarkerHandle.draw(in: ctx, band: band, scale: imageToViewScale)
            } else {
                AnnotationHandle.draw(item: item, in: ctx, scale: imageToViewScale)
            }
        }
        if activeTool == .eraser, let point = eraserLocation, imageBounds.contains(point) {
            drawEraserCursor(in: ctx, at: point, radius: activeLineWidth * imageToViewScale / 2, scale: imageToViewScale)
        }
        ctx.restoreGState()
    }
}
