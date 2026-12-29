import Foundation
import AppKit
import SnapPinCore

/// 全屏截屏交互画布：
/// - 窗口/控件智能吸附（Tab 切换窗口与控件级）
/// - 13×13 像素放大镜 + 实时取色 HUD（C 复制色值，Shift 切换 HEX/RGB/HSL）
/// - 选区拖拽、8 控制点无闪烁缩放、方向键微调、双击快速复制
/// - 矢量标注（矩形/椭圆/箭头/画笔/荧光笔/马赛克/高斯模糊/文字/序号标）与内联中文输入法编辑
@MainActor
final class CaptureCanvasView: NSView, NSTextViewDelegate {
    private enum Phase {
        case idleHover
        case draggingSelection(origin: CGPoint)
        case editing
        case movingSelection(startPoint: CGPoint, originalRect: CGRect)
        case resizingSelection(handle: ResizeHandle, originalRect: CGRect)
        case drawingAnnotation
        case movingAnnotation(id: UUID, lastPoint: CGPoint, didMove: Bool)
        case resizingAnnotation(item: AnnotationItem, origin: CGPoint, handle: AnnotationHandle, didMove: Bool)
        case erasing
        case editingMarker(item: AnnotationItem, origin: CGPoint, handle: MarkerHandle?, didMutate: Bool)
    }

    let capture: DisplayCapture
    private let detector: WindowDetector
    private let mode: CaptureMode

    var onActivateScreen: (() -> Void)?
    var onQuickOCR: ((CGImage) -> Void)?
    private static var recentRegion: LastCaptureRegion?
    private var review: [RedactionMark] = []
    private var scanID: UUID?
    private var preview: NSImage?
    var onComplete: ((CaptureCompletionAction) -> Void)?

    #if NATIVE_GUIDE
    var guideEvent: ((String) -> Void)?
    var isChoosingRegion: Bool { selectionRect.isEmpty }
    var guideItems: [AnnotationItem] { document.items }
    func guideSelect(_ tool: AnnotationTool, in rect: CGRect) {
        if selectionRect.isEmpty {
            selectionRect = rect
            phase = .editing
            clearHoverTargets()
            showToolbar()
            scheduleBackgroundTextLineScan()
        }
        selectTool(tool)
    }
    func guideSize() { presentExactSizeDialog() }
    func guideMask() { performAutoSensitiveRedaction() }
    #endif

    private var phase: Phase = .idleHover
    private var hoverPoint: CGPoint?
    private var hoverHierarchy: [SnapCandidate] = []
    private var hoveredCandidate: SnapCandidate?
    private var manuallyChosenTarget: SnapCandidate?
    private var pendingHoverTarget: SnapCandidate?
    private var hoverSwitchTask: Task<Void, Never>?
    private var pageSections: [CGWindowID: [SnapCandidate]] = [:]
    private var colorBlocks: [CGRect] = []
    private var scanningPage = false
    private var isFocusLocked: Bool = false
    private var selectionRect: CGRect = .zero {
        didSet {
            if oldValue != selectionRect {
                scanID = nil
                preview = nil
            }
        }
    }
    private var lockedAspectRatio: CGFloat? = nil
    private var lastDimensionPillRect: CGRect = .zero
    private var sizeEditor: CaptureSizeEditor?

    private var colorFormat: ColorFormat = AppSettings.shared.defaultColorFormat
    private let document = AnnotationDocument()
    private var activeTool: AnnotationTool = .select
    private var activeColor = AnnotationTool.defaultColor
    private var activeTextBackground: RGBAColor?
    private var toolColors: [AnnotationTool: RGBAColor] = [:]
    private var toolWidths: [AnnotationTool: CGFloat] = [:]
    private var activeLineWidth: CGFloat { toolWidths[activeTool] ?? activeTool.defaultWidth }
    private var eraserStroke: AnnotationErasure?
    private var activeIsFilled: Bool = false
    private var activeBadgeBorderHidden = false
    private var activeBadgeBorderColor: RGBAColor?
    private var activeMosaicStyle: MosaicStyle = .pixelate
    private var draftAnnotation: AnnotationItem?
    private var selectedAnnotationID: UUID?
    private var editingExistingTextID: UUID?
    private var detectedTextLineRects: [CGRect] = []
    private var textLineScanTask: Task<Void, Never>?

    private var toolbarView: CaptureToolbarView!
    private var inlineTextView: NSTextView?
    private var inlineTextOrigin: CGPoint = .zero
    private var trackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(frame: NSRect, capture: DisplayCapture, detector: WindowDetector, mode: CaptureMode) {
        self.capture = capture
        self.detector = detector
        self.mode = mode
        super.init(frame: frame)
        self.wantsLayer = true
        setupToolbar()
        if AppSettings.shared.enableElementSnapping {
            let image = capture.cgImage, size = capture.screenFrame.size
            Task { [weak self] in
                let blocks = await Task.detached(priority: .userInitiated) {
                    ColorBlockDetector.detect(in: image, size: size)
                }.value
                guard let self, !blocks.isEmpty else { return }
                self.colorBlocks = blocks
                if case .idleHover = self.phase, !self.isFocusLocked, let point = self.hoverPoint {
                    self.updateHoverTargets(at: point)
                    self.needsDisplay = true
                }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func selectTool(_ tool: AnnotationTool) {
        #if NATIVE_GUIDE
        guideEvent?(tool.rawValue)
        #endif
        endTextEditing(commit: true)
        selectedAnnotationID = nil
        activeTool = tool
        activeColor = toolColors[tool] ?? tool.initialColor
        refreshToolCursor()
        refreshAnnotationToolbar()
        needsDisplay = true
    }

    private func refreshAnnotationToolbar() {
        if let id = selectedAnnotationID, let item = document.item(withID: id) {
            #if NATIVE_GUIDE
            guideEvent?(item.tool == .mosaic ? item.mosaicStyle.rawValue : item.tool.rawValue)
            #endif
            toolbarView.showSelection(item, scale: 1)
        } else {
            toolbarView.setTool(activeTool, color: activeColor, width: activeLineWidth,
                                filled: activeTool == .stepNumber ? activeBadgeBorderHidden : activeIsFilled,
                                style: activeMosaicStyle, borderColor: activeBadgeBorderColor,
                                textBackground: activeTextBackground)
        }
        toolbarView.updateNextStepNumber(document.nextStepNumber)
        repositionToolbar()
    }

    @discardableResult
    private func editSelected(_ mutation: (inout AnnotationItem) -> Void) -> Bool {
        guard let id = selectedAnnotationID, document.item(withID: id) != nil else { return false }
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
                if !self.editSelected({ $0.applyWidth(width, viewScale: 1) }) {
                    self.toolWidths[self.activeTool] = width
                    self.refreshToolCursor()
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
                #if NATIVE_GUIDE
                self.guideEvent?(style.rawValue)
                #endif
                if !self.editSelected({ $0.mosaicStyle = style }) { self.activeMosaicStyle = style }
            },
            onUndo: { [weak self] in self?.performUndo() },
            onRedo: { [weak self] in self?.performRedo() },
            onOCR: { [weak self] in self?.finishWithOCR() },
            onTranslate: { [weak self] in self?.finishWithTranslate() },
            onAskAI: { [weak self] in self?.finishWithAskAI() },
            onQRCode: { [weak self] in self?.finishWithQRCode() },
            onAutoRedact: { [weak self] in self?.performAutoSensitiveRedaction() },
            onBeautify: { [weak self] in self?.finishWithBeautify() },
            onScrollCapture: { [weak self] in self?.finishWithScrollCapture() },
            onRecordRegion: { [weak self] in self?.finishWithRecordRegion() },
            onExactSize: { [weak self] in self?.presentExactSizeDialog() },
            onPin: { [weak self] in self?.finishWithPin() },
            onSave: { [weak self] in self?.finishWithSave() },
            onCancel: { [weak self] in self?.onComplete?(.cancel) },
            onCopy: { [weak self] in self?.finishWithCopy() }
        )
        toolbarView = CaptureToolbarView(callbacks: callbacks)
        toolbarView.isHidden = true
        addSubview(toolbarView)
    }

    private var currentFontSize: CGFloat {
        14 + activeLineWidth * 2.2
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    func resetToIdleHover() {
        #if NATIVE_GUIDE
        guideEvent?("region")
        #endif
        finishExactSizeEditing(apply: false)
        endTextEditing(commit: false)
        phase = .idleHover
        selectionRect = .zero
        isFocusLocked = false
        clearHoverTargets()
        lockedAspectRatio = nil
        review.removeAll()
        scanID = nil
        preview = nil
        document.clear()
        draftAnnotation = nil
        eraserStroke = nil
        selectedAnnotationID = nil
        textLineScanTask?.cancel()
        textLineScanTask = nil
        detectedTextLineRects = []
        activeTool = .select
        toolbarView.setTool(.select)
        toolbarView.updateUndoRedo(canUndo: false, canRedo: false)
        toolbarView.isHidden = true
        needsDisplay = true
    }

    // MARK: - Mouse Events

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt

        switch phase {
        case .idleHover:
            if !isFocusLocked {
                updateHoverTargets(at: pt)
            }
            NSCursor.crosshair.set()
            needsDisplay = true

        case .editing:
            updateCursor(for: pt, options: event.modifierFlags)

        default:
            break
        }
    }

    func beginHover(atScreenPoint point: CGPoint) {
        let localPoint = CGPoint(x: point.x - capture.screenFrame.minX, y: capture.screenFrame.maxY - point.y)
        guard bounds.contains(localPoint) else { return }
        hoverPoint = localPoint
        updateHoverTargets(at: localPoint)
        needsDisplay = true
    }

    private func updateHoverTargets(at point: CGPoint, immediate: Bool = false) {
        let settings = AppSettings.shared
        hoverHierarchy = detector.detectHierarchy(
            at: point,
            screenFrame: capture.screenFrame,
            viewBounds: bounds,
            enableWindowSnap: settings.enableWindowSnapping,
            enableElementSnap: settings.enableElementSnapping
        )
        if settings.enableElementSnapping,
           let scope = detector.webScope(at: point, screenFrame: capture.screenFrame, viewBounds: bounds) {
            if let sections = pageSections[scope.windowID] {
                hoverHierarchy += sections.filter { $0.localRect.contains(point) }
                hoverHierarchy.sort { $0.localRect.width * $0.localRect.height < $1.localRect.width * $1.localRect.height }
            } else {
                scanPageSections(in: scope)
            }
        }
        let block = settings.enableElementSnapping
            ? detector.colorBlock(at: point, in: colorBlocks, screenFrame: capture.screenFrame)
            : nil
        if let block {
            hoverHierarchy.removeAll { $0.localRect == block.localRect }
            hoverHierarchy.append(block)
            hoverHierarchy.sort { $0.localRect.width * $0.localRect.height < $1.localRect.width * $1.localRect.height }
        }
        if let manuallyChosenTarget, hoverHierarchy.contains(manuallyChosenTarget) {
            return
        }
        manuallyChosenTarget = nil
        let target = block ?? hoverHierarchy.first(where: { $0.kind == .section }) ??
            hoverHierarchy.first(where: \.isAutomaticTarget)
        if block != nil || immediate || hoveredCandidate == nil || target == nil || target == hoveredCandidate {
            cancelPendingHover()
            hoveredCandidate = target
        } else if pendingHoverTarget != target {
            cancelPendingHover()
            pendingHoverTarget = target
            hoverSwitchTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(85))
                guard !Task.isCancelled, let self, case .idleHover = self.phase else { return }
                self.hoveredCandidate = self.pendingHoverTarget
                self.pendingHoverTarget = nil
                self.needsDisplay = true
            }
        }
    }

    private func scanPageSections(in scope: WindowDetector.WebScope) {
        guard !scanningPage else { return }
        let pixelRect = CoordinateConverter.viewLocalToImagePixelRect(
            localRect: scope.rect, scaleFactor: capture.scaleFactor,
            imagePixelWidth: capture.cgImage.width, imagePixelHeight: capture.cgImage.height
        )
        guard let crop = capture.cgImage.cropping(to: pixelRect) else { return }
        scanningPage = true
        Task { [weak self] in
            let regions = await Task.detached(priority: .userInitiated) {
                VisualSnapRegions.detect(in: crop, size: scope.rect.size)
            }.value
            guard let self else { return }
            self.scanningPage = false
            self.pageSections[scope.windowID] = regions.map { region in
                SnapCandidate(kind: .section, localRect: region.offsetBy(dx: scope.rect.minX, dy: scope.rect.minY),
                              label: L10n.t("Page", zh: "页面"))
            }
            if case .idleHover = self.phase, !self.isFocusLocked, let point = self.hoverPoint {
                self.updateHoverTargets(at: point)
                self.needsDisplay = true
            }
        }
    }

    private func cancelPendingHover() {
        hoverSwitchTask?.cancel()
        hoverSwitchTask = nil
        pendingHoverTarget = nil
    }

    private func clearHoverTargets() {
        cancelPendingHover()
        hoverHierarchy = []
        hoveredCandidate = nil
        manuallyChosenTarget = nil
    }

    override func scrollWheel(with event: NSEvent) {
        // 悬停对焦态下，滚轮在控件、内容区与整窗间步进。
        if case .idleHover = phase, abs(event.scrollingDeltaY) > 0.2 {
            let delta = event.scrollingDeltaY > 0 ? 1 : -1
            stepHierarchy(by: delta)
            return
        }
        super.scrollWheel(with: event)
    }

    private func stepHierarchy(by delta: Int, wraps: Bool = false) {
        guard !hoverHierarchy.isEmpty else { return }
        cancelPendingHover()
        let current = hoveredCandidate.flatMap { hoverHierarchy.firstIndex(of: $0) }
        let next = current.map { $0 + delta } ?? (delta < 0 ? 0 : hoverHierarchy.count - 1)
        let index = wraps
            ? (next + hoverHierarchy.count) % hoverHierarchy.count
            : min(max(next, 0), hoverHierarchy.count - 1)
        hoveredCandidate = hoverHierarchy[index]
        manuallyChosenTarget = hoveredCandidate
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        if case .idleHover = phase, !isFocusLocked {
            hoverPoint = nil
            clearHoverTargets()
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        if preview != nil { endPreview(); return }
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt
        if let editor = sizeEditor {
            if let handle = hitTestResizeHandle(at: pt) {
                phase = .resizingSelection(handle: handle, originalRect: editor.previewRect)
            }
            return
        }

        // 点击工具栏实体区域时不触发画布事件（顶部透明浮签预留区自动穿透）
        if !toolbarView.isHidden && toolbarView.hitTest(pt) != nil {
            return
        }

        // 若正在进行内联文字编辑，点击外部先提交
        if let tv = inlineTextView {
            if tv.frame.contains(pt) {
                return
            }
            endTextEditing(commit: true)
            return
        }

        onActivateScreen?()

        switch phase {
        case .idleHover:
            if !isFocusLocked {
                let visibleTarget = hoveredCandidate
                updateHoverTargets(at: pt, immediate: true)
                if let visibleTarget, hoverHierarchy.contains(visibleTarget), hoveredCandidate?.kind != .colorBlock {
                    hoveredCandidate = visibleTarget
                }
            }
            cancelPendingHover()
            phase = .draggingSelection(origin: pt)
            selectionRect = CGRect(origin: pt, size: .zero)
            toolbarView.isHidden = true
            needsDisplay = true

        case .editing:
            // 点击顶部尺寸胶囊直接弹出「精确尺寸与比例锁定」面板
            if lastDimensionPillRect.contains(pt) {
                presentExactSizeDialog()
                return
            }

            if activeTool == .eraser, selectionRect.contains(pt) {
                eraserStroke = AnnotationErasure(at: pt, radius: activeLineWidth / 2)
                phase = .erasing
                needsDisplay = true
                return
            }
            let canSelect = !event.modifierFlags.contains(.option) && activeTool != .eraser
            if canSelect, let (item, handle) = selectedMarkerHandle(at: pt) {
                beginMarkerEdit(item, at: pt, handle: handle)
                return
            }
            if canSelect, let id = selectedAnnotationID, let item = document.item(withID: id),
               item.horizontalMarker == nil, let handle = AnnotationHandle.hit(at: pt, item: item, scale: 1) {
                phase = .resizingAnnotation(item: item, origin: pt, handle: handle, didMove: false)
                handle.cursor.set()
                return
            }

            if let handle = hitTestResizeHandle(at: pt) {
                selectedAnnotationID = nil
                toolbarView.isHidden = true
                phase = .resizingSelection(handle: handle, originalRect: selectionRect)
                needsDisplay = true
                return
            }

            if selectionRect.contains(pt) {
                if canSelect, let hit = document.movableItem(at: pt, selectedID: selectedAnnotationID, scale: 1) {
                    selectedAnnotationID = hit.id
                    refreshAnnotationToolbar()
                    if event.clickCount == 2 && hit.tool == .text {
                        beginTextEditing(at: hit.startPoint, existingItem: hit)
                    } else if hit.horizontalMarker != nil {
                        beginMarkerEdit(hit, at: pt)
                    } else {
                        phase = .movingAnnotation(id: hit.id, lastPoint: pt, didMove: false)
                        NSCursor.openHand.set()
                        needsDisplay = true
                    }
                    return
                }
                let hadSelection = selectedAnnotationID != nil
                selectedAnnotationID = nil
                if hadSelection { refreshAnnotationToolbar() }
                if activeTool == .select {
                    if event.clickCount == 2 {
                        finishWithCopy()
                        return
                    }
                    toolbarView.isHidden = true
                    phase = .movingSelection(startPoint: pt, originalRect: selectionRect)
                } else if activeTool == .text {
                    beginTextEditing(at: pt, existingItem: nil)
                } else {
                    beginDrawingAnnotation(at: pt)
                }
            } else {
                if selectedAnnotationID != nil {
                    selectedAnnotationID = nil
                    refreshAnnotationToolbar()
                    needsDisplay = true
                }
                if activeTool == .select && document.items.isEmpty {
                    phase = .draggingSelection(origin: pt)
                    selectionRect = CGRect(origin: pt, size: .zero)
                    toolbarView.isHidden = true
                    needsDisplay = true
                }
            }

        default:
            break
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let clamped = CGPoint(
            x: min(max(pt.x, bounds.minX), bounds.maxX),
            y: min(max(pt.y, bounds.minY), bounds.maxY)
        )
        hoverPoint = clamped
        let isShift = event.modifierFlags.contains(.shift)

        switch phase {
        case .draggingSelection(let origin):
            selectionRect = CoordinateConverter.normalizedRect(from: origin, to: clamped, square: isShift)
                .intersection(bounds)
            needsDisplay = true

        case .movingSelection(let startPoint, let originalRect):
            let dx = clamped.x - startPoint.x
            let dy = clamped.y - startPoint.y
            let moved = originalRect.offsetBy(dx: dx, dy: dy)
            selectionRect = CoordinateConverter.clampRect(moved, inside: bounds)
            needsDisplay = true

        case .resizingSelection(let handle, let originalRect):
            if let editor = sizeEditor {
                editor.resize(using: handle, to: clamped, from: originalRect)
                return
            }
            var next = handle.resizedRect(from: originalRect, to: clamped, bounds: bounds)
            if let ratio = lockedAspectRatio, ratio > 0 {
                let targetH = max(next.width / ratio, 4)
                if next.minY + targetH <= bounds.maxY {
                    next.size.height = targetH
                } else {
                    next.size.height = max(bounds.maxY - next.minY, 4)
                    next.size.width = next.size.height * ratio
                }
                next = CoordinateConverter.clampRect(next, inside: bounds)
            }
            selectionRect = next
            needsDisplay = true

        case .drawingAnnotation:
            updateDrawingAnnotation(to: clamped, isShift: isShift)
            needsDisplay = true

        case .erasing:
            if eraserStroke?.points.last != clamped { eraserStroke?.points.append(clamped) }
            needsDisplay = true

        case .resizingAnnotation(let original, let origin, let handle, let didMove):
            let delta = CGPoint(x: clamped.x - origin.x, y: clamped.y - origin.y)
            let next = handle.resize(original, by: delta, scale: 1)
            guard didMove || next != original else { return }
            if !didMove { document.beginMutatingItem() }
            document.updateItem(id: original.id) { $0 = next }
            phase = .resizingAnnotation(item: original, origin: origin, handle: handle, didMove: true)
            needsDisplay = true

        case .movingAnnotation(let id, let lastPoint, let didMove):
            guard clamped != lastPoint else { return }
            if !didMove { document.beginMutatingItem() }
            NSCursor.closedHand.set()
            let dx = clamped.x - lastPoint.x
            let dy = clamped.y - lastPoint.y
            document.translateItem(id: id, dx: dx, dy: dy)
            phase = .movingAnnotation(id: id, lastPoint: clamped, didMove: true)
            needsDisplay = true

        case .editingMarker(let original, let origin, let handle, let didMutate):
            guard let band = original.horizontalMarker else { return }
            let delta = CGPoint(x: clamped.x - origin.x, y: clamped.y - origin.y)
            let next = handle?.resize(band, by: delta, inside: selectionRect) ??
                CoordinateConverter.clampRect(band.offsetBy(dx: delta.x, dy: delta.y), inside: selectionRect)
            guard didMutate || next != band else { return }
            (handle?.cursor ?? .closedHand).set()
            if !didMutate { document.beginMutatingItem() }
            document.updateItem(id: original.id) { $0.setHorizontalMarker(next) }
            phase = .editingMarker(item: original, origin: origin, handle: handle, didMutate: true)
            needsDisplay = true

        default:
            break
        }
    }

    private func confirmSelection(copyImmediately: Bool = false) {
        switch mode {
        case .regionPicker:
            onComplete?(.selectedRegion(capture: capture, localRect: selectionRect))
        case .directOCR:
            finishWithOCR()
        case .standard:
            if copyImmediately {
                finishWithCopy()
                return
            }
            phase = .editing
            isFocusLocked = false
            clearHoverTargets()
            showToolbar()
            scheduleBackgroundTextLineScan()
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt

        switch phase {
        case .draggingSelection:
            // 如果几乎没有拖动距离，且当前悬停在某个智能识别的窗口/内容区/控件上，则一键锁定该吸附区域！
            if selectionRect.width < 6 && selectionRect.height < 6 {
                if let candidate = hoveredCandidate {
                    selectionRect = candidate.localRect
                } else {
                    phase = .idleHover
                    selectionRect = .zero
                    needsDisplay = true
                    return
                }
            }

            confirmSelection()

        case .movingSelection, .resizingSelection:
            phase = .editing
            if sizeEditor != nil { needsDisplay = true; return }
            showToolbar()
            scheduleBackgroundTextLineScan()
            needsDisplay = true

        case .drawingAnnotation:
            if activeTool == .pen || activeTool == .highlighter {
                updateDrawingAnnotation(to: pt, isShift: event.modifierFlags.contains(.shift))
            }
            commitDrawingAnnotation(disableSmartSnap: event.modifierFlags.contains(.option))
            phase = .editing
            needsDisplay = true

        case .erasing:
            if let eraserStroke { document.erase(eraserStroke) }
            eraserStroke = nil
            phase = .editing
            toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
            needsDisplay = true

        case .movingAnnotation, .editingMarker, .resizingAnnotation:
            refreshAnnotationToolbar()
            toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
            phase = .editing
            needsDisplay = true

        default:
            break
        }
        if case .editing = phase {
            updateCursor(for: pt, options: event.modifierFlags)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if sizeEditor != nil { finishExactSizeEditing(apply: false); return }
        if preview != nil { endPreview(); return }
        if inlineTextView != nil {
            endTextEditing(commit: false)
            return
        }
        if case .idleHover = phase {
            onComplete?(.cancel)
        } else {
            // 已有选区时右键退回重新选区（再右键退出，符合 Snipaste 手感）
            resetToIdleHover()
        }
    }

    // MARK: - Keyboard Shortcuts

    override func keyDown(with event: NSEvent) {
        // 如果正在内联输入文字，交给 NSTextView 处理
        if inlineTextView != nil {
            super.keyDown(with: event)
            return
        }

        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let keyCode = event.keyCode
        let chars = (event.charactersIgnoringModifiers ?? "").lowercased()

        // Esc
        if event.isPlainEscape {
            handleEscapeKey()
            return
        }

        guard sizeEditor == nil else { return }

        if preview != nil {
            if keyCode == 36 || keyCode == 76 { finishWithCopy() }
            else { endPreview() }
            return
        }
        if case .idleHover = phase, chars == "v", mods.isEmpty {
            guard let rect = Self.recentRegion?.restore(displayID: capture.displayID, bounds: bounds, scale: capture.scaleFactor) else {
                ToastHUD.shared.show(L10n.t("Select the area manually on this display", zh: "当前显示模式无可复用选区，请手动框选"), symbol: "rectangle.dashed")
                return
            }
            onActivateScreen?()
            selectionRect = rect
            confirmSelection()
            return
        }
        if case .editing = phase, (keyCode == 48 || chars == "[" || chars == "]"), !visibleMarks.isEmpty {
            stepReview(back: mods.contains(.shift) || chars == "[")
            return
        }
        if case .editing = phase, chars == "p", mods.isEmpty {
            guard scanID == nil else { return }
            endTextEditing(commit: true)
            if let result = AnnotationRenderer.exportCompositeImage(sourceImage: capture.cgImage,
                cropLocalRect: selectionRect, scaleFactor: capture.scaleFactor, items: document.items) {
                preview = NSImage(cgImage: result, size: selectionRect.size)
                toolbarView.isHidden = true
                needsDisplay = true
            }
            return
        }

        // Tab / Shift+Tab：在当前光标下的区域层级间循环。
        if keyCode == 48, case .idleHover = phase {
            stepHierarchy(by: mods.contains(.shift) ? 1 : -1, wraps: true)
            return
        }

        // 空格键：悬停时锁定/解锁当前智能对焦框（锁定后移动鼠标不漂移，但任意位置拖拽仍可自由框选）
        if keyCode == 49, case .idleHover = phase, hoveredCandidate != nil {
            cancelPendingHover()
            isFocusLocked.toggle()
            needsDisplay = true
            return
        }

        // 悬停态按 C 复制像素色值
        if chars == "c" && mods.isEmpty, case .idleHover = phase, let pt = hoverPoint {
            let color = sampleColor(at: pt)
            onComplete?(.copyColor(color.formatted(as: colorFormat)))
            return
        }

        // Enter（主键盘/小键盘回车）：按当前模式确认吸附区域或选区
        if keyCode == 36 || keyCode == 76 {
            if case .idleHover = phase {
                if !isFocusLocked, let point = hoverPoint, hoveredCandidate?.localRect.contains(point) != true {
                    updateHoverTargets(at: point, immediate: true)
                }
                if let candidate = hoveredCandidate {
                    selectionRect = candidate.localRect
                    confirmSelection(copyImmediately: true)
                    return
                }
            } else if case .editing = phase {
                confirmSelection(copyImmediately: true)
                return
            } else if case .draggingSelection = phase, case .directOCR = mode {
                confirmSelection()
                return
            }
        }

        // 悬停态按 ⌘A 全选当前屏幕
        if chars == "a" && mods.contains(.command) {
            selectionRect = bounds
            if case .standard = mode {
                phase = .editing
                isFocusLocked = false
                clearHoverTargets()
                showToolbar()
                needsDisplay = true
            } else {
                confirmSelection()
            }
            return
        }

        guard case .editing = phase else { return }

        // Delete / Backspace：删除当前点选的单个标注（支持 ⌘Z 撤销）
        if (keyCode == 51 || keyCode == 117), let selID = selectedAnnotationID {
            if document.remove(id: selID) {
                selectedAnnotationID = nil
                refreshAnnotationToolbar()
                toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
                toolbarView.updateNextStepNumber(document.nextStepNumber)
                needsDisplay = true
            }
            return
        }

        // 撤销 / 重做
        if mods.contains(.command) && chars == "z" {
            if mods.contains(.shift) {
                performRedo()
            } else {
                performUndo()
            }
            return
        }

        // Enter / ⌘C 完成复制
        if keyCode == 36 || keyCode == 76 || (mods.contains(.command) && chars == "c") {
            finishWithCopy()
            return
        }

        // ⌘S 保存
        if mods.contains(.command) && chars == "s" {
            finishWithSave()
            return
        }

        // T 或 ⌘P 贴图
        if (chars == "t" && mods.isEmpty) || (mods.contains(.command) && chars == "p") {
            finishWithPin()
            return
        }

        // O 触发 OCR，Q 触发二维码识别，B 触发美化套壳，D 弹出精确尺寸/比例设置
        if chars == "o", mods == .shift {
            if let image = exportSelectionImage() { onQuickOCR?(image) }
            return
        }
        if chars == "o" && mods.isEmpty {
            finishWithOCR()
            return
        }
        if chars == "f" && mods.isEmpty {
            finishWithTranslate()
            return
        }
        if chars == "a" && mods.isEmpty {
            finishWithAskAI()
            return
        }
        if chars == "q" && mods.isEmpty {
            finishWithQRCode()
            return
        }
        if chars == "b" && mods.isEmpty {
            finishWithBeautify()
            return
        }
        if chars == "l" && mods.isEmpty {
            finishWithScrollCapture()
            return
        }
        if chars == "r" && mods.isEmpty {
            finishWithRecordRegion()
            return
        }
        if chars == "x" && mods.isEmpty {
            performAutoSensitiveRedaction()
            return
        }
        if chars == "d" && mods.subtracting(.capsLock).isEmpty {
            presentExactSizeDialog()
            return
        }

        // 数字键 1-9 及 M 快速切换标注工具
        if mods.isEmpty {
            let toolMap: [String: AnnotationTool] = [
                "1": .rectangle, "2": .ellipse, "3": .arrow, "4": .pen,
                "5": .highlighter, "6": .mosaic, "7": .text, "8": .stepNumber,
                "9": .spotlight, "m": .ruler, "e": .eraser
            ]
            if let mapped = toolMap[chars] {
                let next: AnnotationTool = (activeTool == mapped) ? .select : mapped
                selectTool(next)
                return
            }
        }

        // 方向键：普通移动选区位置（1pt / Shift 10pt）；按住 Option(⌥) 微调选区宽高（1pt / Shift 10pt）
        let step: CGFloat = mods.contains(.shift) ? 10 : 1
        if mods.contains(.option) {
            var next = selectionRect
            switch keyCode {
            case 123: next.size.width = max(next.width - step, 10)
            case 124: next.size.width = min(next.width + step, bounds.maxX - next.minX)
            case 125: next.size.height = min(next.height + step, bounds.maxY - next.minY)
            case 126: next.size.height = max(next.height - step, 10)
            default: return
            }
            selectionRect = CoordinateConverter.clampRect(next, inside: bounds)
        } else {
            switch keyCode {
            case 123: selectionRect = CoordinateConverter.clampRect(selectionRect.offsetBy(dx: -step, dy: 0), inside: bounds)
            case 124: selectionRect = CoordinateConverter.clampRect(selectionRect.offsetBy(dx: step, dy: 0), inside: bounds)
            case 125: selectionRect = CoordinateConverter.clampRect(selectionRect.offsetBy(dx: 0, dy: step), inside: bounds)
            case 126: selectionRect = CoordinateConverter.clampRect(selectionRect.offsetBy(dx: 0, dy: -step), inside: bounds)
            default: return
            }
        }
        repositionToolbar()
        needsDisplay = true
    }

    override func flagsChanged(with event: NSEvent) {
        if case .editing = phase, let hoverPoint {
            updateCursor(for: hoverPoint, options: event.modifierFlags)
        }
        // 悬停态按一下 Shift 切换取色器格式（HEX / RGB / HSL）
        if case .idleHover = phase, event.modifierFlags.contains(.shift), event.keyCode == 56 || event.keyCode == 60 {
            colorFormat = colorFormat.next()
            needsDisplay = true
        }
    }

    func cancelTransientInteraction() -> Bool {
        if toolbarView.dismissMosaicPicker() { return true }
        if sizeEditor != nil { finishExactSizeEditing(apply: false); return true }
        if preview != nil { endPreview(); return true }
        if inlineTextView != nil {
            endTextEditing(commit: false)
            return true
        }
        return false
    }

    func handleEscapeKey() {
        if cancelTransientInteraction() { return }
        scanID = nil
        onComplete?(.cancel)
    }

    // MARK: - Annotations

    private func selectedMarkerHandle(at point: CGPoint) -> (AnnotationItem, MarkerHandle)? {
        guard let id = selectedAnnotationID, let item = document.item(withID: id),
              activeTool != .eraser,
              let band = item.horizontalMarker,
              let handle = MarkerHandle.hit(at: point, band: band) else { return nil }
        return (item, handle)
    }

    private func beginMarkerEdit(_ item: AnnotationItem, at point: CGPoint, handle: MarkerHandle? = nil) {
        selectedAnnotationID = item.id
        phase = .editingMarker(item: item, origin: point, handle: handle, didMutate: false)
        (handle?.cursor ?? .openHand).set()
        needsDisplay = true
    }

    private func beginDrawingAnnotation(at point: CGPoint) {
        phase = .drawingAnnotation
        var item = AnnotationItem(
            tool: activeTool,
            color: activeColor,
            lineWidth: activeLineWidth,
            isFilled: activeIsFilled,
            startPoint: point,
            endPoint: point,
            points: [point],
            fontSize: currentFontSize,
            stepNumber: document.nextStepNumber,
            mosaicStyle: activeMosaicStyle
        )
        if activeTool == .stepNumber {
            item.stepRadius = activeLineWidth
            item.stepBorderHidden = activeBadgeBorderHidden
            item.stepBorderColor = activeBadgeBorderColor
        }
        if activeTool == .spotlight { item.spotlightOutlineWidth = activeLineWidth }
        if activeTool == .highlighter { item.highlighterHeight = activeLineWidth }
        if activeTool == .mosaic { item.mosaicPatternSize = activeLineWidth }
        draftAnnotation = item
        needsDisplay = true
    }

    private func updateDrawingAnnotation(to point: CGPoint, isShift: Bool) {
        guard var draft = draftAnnotation else { return }
        switch draft.tool {
        case .pen, .highlighter:
            if let last = draft.points.last, hypot(point.x - last.x, point.y - last.y) >= 1.5 {
                draft.points.append(point)
            }
            draft.endPoint = point

        case .rectangle, .ellipse:
            if isShift {
                let rect = CoordinateConverter.normalizedRect(from: draft.startPoint, to: point, square: true)
                draft.endPoint = CGPoint(
                    x: point.x >= draft.startPoint.x ? rect.maxX : rect.minX,
                    y: point.y >= draft.startPoint.y ? rect.maxY : rect.minY
                )
            } else {
                draft.endPoint = point
            }

        case .ruler:
            if isShift {
                let dx = abs(point.x - draft.startPoint.x)
                let dy = abs(point.y - draft.startPoint.y)
                draft.endPoint = dx >= dy
                    ? CGPoint(x: point.x, y: draft.startPoint.y)
                    : CGPoint(x: draft.startPoint.x, y: point.y)
            } else {
                draft.endPoint = point
            }

        default:
            draft.endPoint = point
        }
        draftAnnotation = draft
    }

    private func scheduleBackgroundTextLineScan() {
        textLineScanTask?.cancel()
        textLineScanTask = nil
        detectedTextLineRects = []
        let rect = selectionRect
        guard rect.width >= 30, rect.height >= 20 else {
            document.resolvePendingPenStrokes(textRows: [])
            return
        }

        let pixelRect = CoordinateConverter.viewLocalToImagePixelRect(
            localRect: rect,
            scaleFactor: capture.scaleFactor,
            imagePixelWidth: capture.cgImage.width,
            imagePixelHeight: capture.cgImage.height
        )
        guard let crop = capture.cgImage.cropping(to: pixelRect) else {
            document.resolvePendingPenStrokes(textRows: [])
            return
        }

        textLineScanTask = Task { [weak self] in
            let rects = (try? await OCRService.annotationTextLineRects(in: crop)) ?? []
            guard !Task.isCancelled else { return }
            let localRects = rects.map { nr in
                return CGRect(
                    x: rect.minX + nr.minX * rect.width,
                    y: rect.minY + nr.minY * rect.height,
                    width: nr.width * rect.width,
                    height: nr.height * rect.height
                )
            }
            guard let self else { return }
            self.textLineScanTask = nil
            self.detectedTextLineRects = localRects
            self.document.resolvePendingPenStrokes(textRows: localRects)
            self.needsDisplay = true
        }
    }

    private func commitDrawingAnnotation(disableSmartSnap: Bool = false) {
        guard let draft = draftAnnotation else { return }
        draftAnnotation = nil

        let shouldCommit: Bool = {
            switch draft.tool {
            case .stepNumber:
                return true
            case .pen, .highlighter:
                return !draft.points.isEmpty
            default:
                return hypot(draft.endPoint.x - draft.startPoint.x, draft.endPoint.y - draft.startPoint.y) >= 3
            }
        }()

        if shouldCommit {
            if draft.tool == .highlighter {
                let marks = disableSmartSnap ? [draft] : StrokeSmartSnapper.snapHighlighter(draft, textLineRects: detectedTextLineRects,
                        heightScale: activeLineWidth / AnnotationTool.highlighter.defaultWidth)
                document.addOrMergeSameColorHighlighters(marks.map { mark in
                    guard let band = mark.horizontalMarker else { return mark }
                    var fitted = mark
                    fitted.setHorizontalMarker(CoordinateConverter.clampRect(band, inside: selectionRect))
                    return fitted
                })
            } else if draft.tool == .pen && !disableSmartSnap {
                document.addPenStroke(draft, textRows: textLineScanTask == nil ? detectedTextLineRects : nil)
            } else {
                document.add(draft)
            }
            toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
            toolbarView.updateNextStepNumber(document.nextStepNumber)
        }
    }

    private func beginTextEditing(at point: CGPoint, existingItem: AnnotationItem? = nil) {
        endTextEditing(commit: true)
        inlineTextOrigin = point
        editingExistingTextID = existingItem?.id

        let fontSz = existingItem?.fontSize ?? currentFontSize
        let textColor = existingItem?.color ?? activeColor
        let maxW = max(selectionRect.maxX - point.x - 8, 120)
        let maxH = max(selectionRect.maxY - point.y - 8, 42)
        let tv = InlineAnnotationTextView(frame: NSRect(x: point.x, y: point.y, width: min(260, maxW), height: min(38, maxH)))
        tv.isRichText = false
        tv.drawsBackground = true
        let background = existingItem == nil ? activeTextBackground : existingItem?.textBackgroundColor
        tv.backgroundColor = background.flatMap { NSColor(cgColor: $0.cgColor) } ?? .clear
        tv.textColor = NSColor(cgColor: textColor.cgColor)
        tv.insertionPointColor = tv.textColor ?? .white
        tv.font = NSFont.systemFont(ofSize: fontSz, weight: .medium)
        if let existing = existingItem {
            tv.string = existing.text
        }
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = true
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: maxW, height: maxH)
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
        textDidChange(Notification(name: NSText.didChangeNotification, object: tv))
        needsDisplay = true
    }

    func endTextEditing(commit: Bool) {
        guard let tv = inlineTextView else { return }
        let content = tv.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let editingID = editingExistingTextID
        tv.removeFromSuperview()
        inlineTextView = nil
        editingExistingTextID = nil
        window?.makeFirstResponder(self)
        needsDisplay = true

        if commit {
            if let editingID {
                if content.isEmpty {
                    document.remove(id: editingID)
                } else {
                    document.updateText(id: editingID, text: content)
                }
                toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
                needsDisplay = true
            } else if !content.isEmpty {
                let item = AnnotationItem(
                    tool: .text,
                    color: activeColor,
                    lineWidth: activeLineWidth,
                    startPoint: inlineTextOrigin,
                    text: content,
                    fontSize: currentFontSize,
                    textBackgroundColor: activeTextBackground
                )
                document.add(item)
                toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
                needsDisplay = true
            }
        }
    }

    func textDidChange(_ notification: Notification) {
        guard let tv = inlineTextView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let newW = min(max(used.width + 24, 140), max(selectionRect.maxX - inlineTextOrigin.x - 4, 140))
        let newH = min(max(used.height + 12, currentFontSize + 14), max(selectionRect.maxY - inlineTextOrigin.y - 4, 40))
        tv.frame.size = NSSize(width: newW, height: newH)
    }

    private func performUndo() {
        #if NATIVE_GUIDE
        guideEvent?("undo")
        #endif
        document.undo()
        refreshAnnotationToolbar()
        toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
        toolbarView.updateNextStepNumber(document.nextStepNumber)
        needsDisplay = true
    }

    private func performRedo() {
        #if NATIVE_GUIDE
        guideEvent?("redo")
        #endif
        document.redo()
        refreshAnnotationToolbar()
        toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
        toolbarView.updateNextStepNumber(document.nextStepNumber)
        needsDisplay = true
    }

    // MARK: - Export & Finish

    var selectionSourceApp: SourceAppInfo? {
        guard !selectionRect.isEmpty, !CapturePrivacy.isPrivate(capture.cgImage) else { return nil }
        // 画布与 Quartz 均以点为单位、Y 轴向下，只需平移到当前显示器的全局原点。
        let origin = CoordinateConverter.viewLocalToQuartz(
            localPoint: selectionRect.origin,
            screenAppKitFrame: capture.screenFrame,
            primaryScreenHeight: NSScreen.screens.first?.frame.height ?? CGDisplayBounds(CGMainDisplayID()).height
        )
        return detector.dominantAppInfo(forQuartzRect: CGRect(origin: origin, size: selectionRect.size))
    }

    private func rememberRegion() {
        guard !CapturePrivacy.isPrivate(capture.cgImage), selectionRect.width >= 2, selectionRect.height >= 2 else { return }
        Self.recentRegion = LastCaptureRegion(displayID: capture.displayID, size: bounds.size,
                                              scale: capture.scaleFactor, rect: selectionRect)
    }

    private func exportSelectionImage(keepLiveAnnotations: Bool = false) -> CGImage? {
        guard scanID == nil else {
            ToastHUD.shared.show(L10n.t("Please wait for the privacy scan", zh: "请等待隐私扫描完成后再导出"), symbol: "eye.slash")
            return nil
        }
        rememberRegion()
        endTextEditing(commit: true)
        guard selectionRect.width >= 2, selectionRect.height >= 2 else { return nil }
        return EditableCapture.render(
            source: capture.cgImage,
            crop: selectionRect,
            scale: capture.scaleFactor,
            items: document.items,
            keepLiveAnnotations: keepLiveAnnotations
        )
    }

    private func finishWithCopy() {
        guard let img = exportSelectionImage() else { return }
        onComplete?(.copy(img))
    }

    private func finishWithPin() {
        guard let img = exportSelectionImage(keepLiveAnnotations: true) else { return }
        let globalFrame = CoordinateConverter.viewLocalToAppKitGlobal(
            localRect: selectionRect,
            screenAppKitFrame: capture.screenFrame
        )
        onComplete?(.pin(img, globalFrame: globalFrame))
    }

    private func finishWithSave() {
        guard let img = exportSelectionImage() else { return }
        onComplete?(.save(img))
    }

    private func finishWithOCR() {
        guard let img = exportSelectionImage() else {
            if case .directOCR = mode { resetToIdleHover() }
            return
        }
        onComplete?(.ocr(img))
    }

    private func finishWithTranslate() {
        guard let img = exportSelectionImage() else { return }
        let globalFrame = CoordinateConverter.viewLocalToAppKitGlobal(
            localRect: selectionRect,
            screenAppKitFrame: capture.screenFrame
        )
        onComplete?(.translate(img, anchorGlobalFrame: globalFrame))
    }

    private func finishWithAskAI() {
        guard let img = exportSelectionImage() else { return }
        onComplete?(.askAI(img))
    }

    private func finishWithQRCode() {
        guard let img = exportSelectionImage() else { return }
        onComplete?(.qrCode(img))
    }

    private func finishWithBeautify() {
        guard let img = exportSelectionImage() else { return }
        onComplete?(.beautify(img))
    }

    private func finishWithScrollCapture() {
        endTextEditing(commit: false)
        guard selectionRect.width >= 20, selectionRect.height >= 20 else { return }
        rememberRegion()
        onComplete?(.scrollCapture(capture: capture, localRect: selectionRect))
    }

    private func finishWithRecordRegion() {
        endTextEditing(commit: false)
        guard selectionRect.width >= 32, selectionRect.height >= 32 else { return }
        rememberRegion()
        onComplete?(.recordRegion(capture: capture, localRect: selectionRect))
    }

    /// 一键自动识别选区内的隐私敏感信息并生成可撤销马赛克（首次使用会先引导用户确认规则配置）
    private func performAutoSensitiveRedaction() {
        #if NATIVE_GUIDE
        guideEvent?("mask")
        #endif
        if !AppSettings.shared.hasConfiguredPrivacyRedaction {
            PrivacyRedactionConfigWindowController.shared.present(isFirstTime: true) { [weak self] in
                self?.executeAutoSensitiveRedaction()
            }
            return
        }
        executeAutoSensitiveRedaction()
    }

    private var visibleMarks: [RedactionMark] {
        guard !review.isEmpty else { return [] }
        let ids = Set(document.items.lazy.filter { $0.tool == .mosaic && $0.boundingRect.intersects(self.selectionRect) }.map(\.id))
        return review.filter { ids.contains($0.annotation.id) }
    }

    private func stepReview(back: Bool) {
        let marks = visibleMarks
        guard !marks.isEmpty else { return }
        let index = marks.firstIndex { $0.annotation.id == selectedAnnotationID } ?? (back ? 0 : -1)
        selectedAnnotationID = marks[(index + marks.count + (back ? -1 : 1)) % marks.count].annotation.id
        needsDisplay = true
    }

    private func endPreview() {
        preview = nil
        showToolbar()
        needsDisplay = true
    }

    private func executeAutoSensitiveRedaction() {
        endTextEditing(commit: true)
        guard scanID == nil, case .editing = phase,
              let cropImg = AnnotationRenderer.exportCompositeImage(sourceImage: capture.cgImage,
                cropLocalRect: selectionRect, scaleFactor: capture.scaleFactor, items: document.items) else { return }
        let token = UUID()
        scanID = token
        let rectSnapshot = selectionRect
        let previousItems = document.items
        let enabledCats = AppSettings.shared.enabledSensitiveCategories
        let customKws = SensitiveTextDetector.parseCustomKeywords(AppSettings.shared.customSensitiveKeywords)
        ToastHUD.shared.show(L10n.t("Scanning…", zh: "正在扫描敏感信息…"), symbol: "eye.slash.fill", accent: .systemYellow, duration: 1.2)

        Task { [weak self] in
            do {
                let hits = try await OCRService.detectSensitiveNormalizedRects(
                    in: cropImg, enabledCategories: enabledCats, customKeywords: customKws)
                guard let self, self.scanID == token else { return }
                self.scanID = nil
                guard case .editing = self.phase, self.document.items == previousItems, self.preview == nil else {
                    ToastHUD.shared.show(L10n.t("Image changed. Press X to scan again.", zh: "画面已变更，请按 X 重新扫描"), symbol: "arrow.clockwise")
                    return
                }
                let batch = hits.compactMap {
                    RedactionMark(category: $0.category, normalized: $0.normalizedRect, selection: rectSnapshot, color: self.activeColor)
                }
                guard !batch.isEmpty else {
                    ToastHUD.shared.show(L10n.t("No matches. Check manually. 6 to mask, P to preview.", zh: "未命中，仍需人工核对 · 6 补框 · P 预览"), symbol: "eye", accent: .systemYellow, duration: 3)
                    return
                }
                self.document.addBatch(batch.map(\.annotation))
                self.review.append(contentsOf: batch)
                self.selectedAnnotationID = batch.first?.annotation.id
                self.toolbarView.updateUndoRedo(canUndo: self.document.canUndo, canRedo: self.document.canRedo)
                self.needsDisplay = true
                SoundFeedback.play(.pin)
                ToastHUD.shared.show(L10n.t("Check all masks · ⌘Z undoes this batch", zh: "请逐处复核 · ⌘Z 撤销本批遮挡"), symbol: "eye.slash.fill", accent: .systemYellow)
            } catch {
                guard let self, self.scanID == token else { return }
                self.scanID = nil
                ToastHUD.shared.show(error.localizedDescription, symbol: "exclamationmark.triangle.fill", accent: .systemRed)
            }
        }
    }

    private func presentExactSizeDialog() {
        #if NATIVE_GUIDE
        guideEvent?("size")
        #endif
        guard case .editing = phase, !selectionRect.isEmpty, sizeEditor == nil else { return }
        endTextEditing(commit: true)
        let editor = CaptureSizeEditor(selection: selectionRect, limits: bounds,
            scale: capture.scaleFactor, aspectRatio: lockedAspectRatio)
        editor.onChange = { [weak self] in self?.needsDisplay = true }
        editor.onFinish = { [weak self] apply in self?.finishExactSizeEditing(apply: apply) }

        sizeEditor = editor
        toolbarView.isHidden = true
        addSubview(editor)
        editor.focusWidth()
        needsDisplay = true
    }

    private func finishExactSizeEditing(apply: Bool) {
        guard let editor = sizeEditor else { return }
        sizeEditor = nil
        phase = .editing
        window?.makeFirstResponder(self)
        editor.removeFromSuperview()
        if apply {
            selectionRect = editor.previewRect
            lockedAspectRatio = editor.ratio
            scheduleBackgroundTextLineScan()
        }
        showToolbar()
        needsDisplay = true
    }

    // MARK: - Toolbar Placement & Hit Testing

    private func showToolbar() {
        #if NATIVE_GUIDE
        guideEvent?("selection")
        #endif
        toolbarView.isHidden = false
        repositionToolbar()
    }

    private func repositionToolbar() {
        guard !toolbarView.isHidden else { return }
        let barSize = toolbarView.preferredSize
        let margin: CGFloat = 10
        let tipOffset = CaptureToolbarView.tipReserveHeight

        // 针对截图选区底部外侧「水平居中对齐」显示，并安全限制在屏幕边界内
        var x = selectionRect.midX - barSize.width / 2
        x = min(max(x, bounds.minX + margin), bounds.maxX - barSize.width - margin)

        // 主条本体位于 toolbarView.minY + tipOffset，所以整体向上回退 tipOffset 以紧贴选区底部外侧
        var y = selectionRect.maxY + margin - tipOffset
        if y + barSize.height > bounds.maxY - margin {
            // 底部放不下（例如贴近 Dock）时自动翻到选区顶部外侧居中
            y = selectionRect.minY - barSize.height - margin
            if y < bounds.minY + margin {
                // 全屏选区时贴在底部内侧居中
                y = bounds.maxY - barSize.height - margin * 1.5
            }
        }
        toolbarView.frame = NSRect(origin: CGPoint(x: x, y: y), size: barSize)
    }

    private func hitTestResizeHandle(at point: CGPoint) -> ResizeHandle? {
        let hitRadius: CGFloat = 9
        let rect = sizeEditor?.previewRect ?? selectionRect
        for handle in ResizeHandle.allCases {
            let c = handle.center(in: rect)
            if hypot(point.x - c.x, point.y - c.y) <= hitRadius {
                return handle
            }
        }
        return nil
    }

    private func refreshToolCursor() {
        guard let window else { return }
        updateCursor(for: convert(window.mouseLocationOutsideOfEventStream, from: nil),
                     options: NSEvent.modifierFlags)
    }

    private func updateCursor(for point: CGPoint, options: NSEvent.ModifierFlags = []) {
        if let editor = sizeEditor {
            if editor.frame.contains(point) { return }
            setResizeCursor(for: hitTestResizeHandle(at: point))
            return
        }
        if !toolbarView.isHidden && toolbarView.hitTest(point) != nil {
            NSCursor.arrow.set()
            return
        }
        if inlineTextView?.frame.contains(point) == true {
            NSCursor.iBeam.set()
            return
        }
        if lastDimensionPillRect.contains(point) {
            NSCursor.pointingHand.set()
            return
        }
        if activeTool == .eraser, selectionRect.contains(point) {
            AnnotationCursorProvider.cursor(for: activeTool, lineWidth: activeLineWidth).set()
            return
        }
        let canSelect = !options.contains(.option) && activeTool != .eraser
        if canSelect, let (_, handle) = selectedMarkerHandle(at: point) {
            handle.cursor.set()
            return
        }
        if canSelect, let id = selectedAnnotationID, let item = document.item(withID: id),
           item.horizontalMarker == nil, let handle = AnnotationHandle.hit(at: point, item: item, scale: 1) {
            handle.cursor.set()
            return
        }
        if let handle = hitTestResizeHandle(at: point) {
            setResizeCursor(for: handle)
            return
        }
        if selectionRect.contains(point) {
            if canSelect, document.movableItem(at: point, selectedID: selectedAnnotationID, scale: 1) != nil {
                NSCursor.openHand.set()
                return
            }
            AnnotationCursorProvider.cursor(for: activeTool, lineWidth: activeLineWidth,
                                            selectionCursor: .openHand).set()
        } else {
            NSCursor.arrow.set()
        }
    }

    private func setResizeCursor(for handle: ResizeHandle?) {
        switch handle {
        case .left, .right: NSCursor.resizeLeftRight.set()
        case .top, .bottom: NSCursor.resizeUpDown.set()
        case .topLeft: PinResizeZone.topLeft.cursor.set()
        case .topRight: PinResizeZone.topRight.cursor.set()
        case .bottomLeft: PinResizeZone.bottomLeft.cursor.set()
        case .bottomRight: PinResizeZone.bottomRight.cursor.set()
        case nil: NSCursor.arrow.set()
        }
    }

    private func sampleColor(at localPoint: CGPoint) -> RGBAColor {
        guard let buf = capture.pixelBuffer else { return RGBAColor(r: 0, g: 0, b: 0) }
        let px = Int((localPoint.x * capture.scaleFactor).rounded())
        let py = Int((localPoint.y * capture.scaleFactor).rounded())
        return buf.colorAt(x: px, y: py)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        lastDimensionPillRect = .zero

        if let preview {
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fill(bounds)
            preview.draw(in: selectionRect, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
            return
        }
        // 1. 绘制冻结的原始高清桌面画面（respectFlipped 自动保证方向正确）
        capture.nsImage.draw(
            in: bounds,
            from: .zero,
            operation: .copy,
            fraction: 1.0,
            respectFlipped: true,
            hints: nil
        )

        // 2. 确定当前高亮的镂空矩形（选区或智能吸附预览框）
        let activeSpotlight: CGRect? = sizeEditor?.previewRect ?? {
            switch phase {
            case .idleHover:
                return hoveredCandidate?.localRect
            default:
                return (selectionRect.width >= 1 && selectionRect.height >= 1) ? selectionRect : nil
            }
        }()

        // 3. 绘制暗化遮罩（选区内部保持 100% 原始亮度，选区外明显压暗以突出目标区域）
        ctx.saveGState()
        let dimPath = CGMutablePath()
        dimPath.addRect(bounds)
        if let spot = activeSpotlight {
            dimPath.addRect(spot)
        }
        ctx.addPath(dimPath)
        let dimAlpha: CGFloat = activeSpotlight != nil ? 0.54 : 0.42
        ctx.setFillColor(NSColor.black.withAlphaComponent(dimAlpha).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        // 4. 在选区内绘制所有矢量标注与实时草稿
        if let spot = activeSpotlight, phaseKeyIsSelected {
            ctx.saveGState()
            ctx.clip(to: spot)
            var allItems = eraserStroke.map(document.previewErasing) ?? document.items
            if let editingExistingTextID { allItems.removeAll { $0.id == editingExistingTextID } }
            if let draft = draftAnnotation {
                allItems.append(draft)
            }
            AnnotationRenderer.render(
                items: allItems,
                in: ctx,
                sourceImage: capture.cgImage,
                imageScale: capture.scaleFactor,
                canvasBounds: spot
            )

            // 绘制当前选中标注的蓝色虚线高亮框（提示可拖拽移动 / Delete 单删 / 文字双击重编）
            if let selID = selectedAnnotationID, selID != editingExistingTextID, let selItem = document.item(withID: selID) {
                let b = selItem.selectionFrame(scale: 1)
                ctx.saveGState()
                ctx.setStrokeColor(NSColor.systemCyan.cgColor)
                ctx.setLineWidth(1.5)
                ctx.setLineDash(phase: 0, lengths: [5, 3])
                ctx.stroke(b)
                if let band = selItem.horizontalMarker {
                    MarkerHandle.draw(in: ctx, band: band)
                } else {
                    AnnotationHandle.draw(item: selItem, in: ctx, scale: 1)
                }
                ctx.restoreGState()
            }
            ctx.restoreGState()
        }

        // 5. 绘制选区边框、四角对焦括号、尺寸胶囊与 8 控制点
        if let spot = activeSpotlight {
            let isHoverPreview: Bool = {
                if case .idleHover = phase { return true }
                return false
            }()

            let borderColor: NSColor = {
                if isHoverPreview {
                    if isFocusLocked { return .systemOrange }
                    switch hoveredCandidate?.kind {
                    case .element: return .systemTeal
                    case .content, .section, .colorBlock: return .systemCyan
                    case .window:  return .systemBlue
                    case .none: return .systemIndigo
                    }
                }
                return NSColor(calibratedRed: 0.16, green: 0.65, blue: 1.0, alpha: 1.0)
            }()

            ctx.saveGState()
            ctx.setStrokeColor(borderColor.cgColor)
            ctx.setLineWidth(isHoverPreview ? (isFocusLocked ? 3.0 : 2.2) : 1.5)
            ctx.stroke(spot.insetBy(dx: 0.5, dy: 0.5))

            // 悬停自动对焦时绘制相机取景四角高亮括号，视觉更直观
            if isHoverPreview {
                drawFocusBrackets(around: spot, color: borderColor, in: ctx)
            }
            ctx.restoreGState()

            // 绘制尺寸与吸附层级胶囊
            let pw = Int((spot.width * capture.scaleFactor).rounded())
            let ph = Int((spot.height * capture.scaleFactor).rounded())
            var pillText = "\(pw) × \(ph) px"
            if isHoverPreview, let candidate = hoveredCandidate {
                let levelInfo = manuallyChosenTarget != nil && hoverHierarchy.count > 1
                    ? hoverHierarchy.firstIndex(of: candidate).map { " (\($0 + 1)/\(hoverHierarchy.count))" } ?? ""
                    : ""
                let lockTag = isFocusLocked ? L10n.t(" 🔒 Locked", zh: " 🔒已锁定") : ""
                pillText = "\(candidate.label) · \(candidate.kind.title)\(levelInfo) · \(pw) × \(ph)\(lockTag)"
            } else if case .editing = phase, sizeEditor == nil {
                if lockedAspectRatio != nil {
                    pillText += L10n.t(" · Aspect locked", zh: " · 比例锁定")
                }
                pillText += L10n.t(" (click or press D to resize)", zh: "（点此 / D 改尺寸）")
            }
            if isHoverPreview, Self.recentRegion?.displayID == capture.displayID {
                pillText += L10n.t(" · V Reuse area", zh: " · V 复用选区")
            }
            if case .editing = phase {
                let marks = visibleMarks
                if !marks.isEmpty {
                    if let i = marks.firstIndex(where: { $0.annotation.id == selectedAnnotationID }) {
                        pillText += " · \(i + 1)/\(marks.count) \(marks[i].category.title)"
                    }
                    pillText += L10n.t(" · Tab Review · 6 Mask · P Preview / Esc Back", zh: " · Tab 逐处复核 · 6 补框 · P 预览 / Esc 返回")
                }
            }
            let pillRect = drawDimensionPill(text: pillText, above: spot, in: ctx)

            // 在编辑态绘制 8 个控制点
            if sizeEditor != nil {
                drawResizeHandles(for: spot, accent: borderColor, in: ctx)
            } else if case .editing = phase {
                lastDimensionPillRect = pillRect
                drawResizeHandles(for: spot, accent: borderColor, in: ctx)
            }
        }

        // 6. 悬停或拖动选区时，绘制十字准星与 13×13 像素放大镜 HUD
        let showMagnifier: Bool = {
            switch phase {
            case .idleHover, .draggingSelection, .resizingSelection:
                return true
            default:
                return false
            }
        }()

        if showMagnifier, sizeEditor == nil, let pt = hoverPoint {
            if case .idleHover = phase {
                drawCrosshair(at: pt, in: ctx)
            }
            drawMagnifierHUD(near: pt, in: ctx)
        }
    }

    private var phaseKeyIsSelected: Bool {
        if case .idleHover = phase { return false }
        return true
    }

    private func drawResizeHandles(for rect: CGRect, accent: NSColor, in ctx: CGContext) {
        let r: CGFloat = 4.2
        for handle in ResizeHandle.allCases {
            let c = handle.center(in: rect)
            let dot = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: dot)
            ctx.setStrokeColor(accent.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: dot)
        }
    }

    private func drawCrosshair(at pt: CGPoint, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.32).cgColor)
        ctx.setLineWidth(0.75)
        ctx.setLineDash(phase: 0, lengths: [4, 4])
        ctx.move(to: CGPoint(x: bounds.minX, y: pt.y))
        ctx.addLine(to: CGPoint(x: bounds.maxX, y: pt.y))
        ctx.move(to: CGPoint(x: pt.x, y: bounds.minY))
        ctx.addLine(to: CGPoint(x: pt.x, y: bounds.maxY))
        ctx.strokePath()
        ctx.restoreGState()
    }

    @discardableResult
    private func drawDimensionPill(text: String, above rect: CGRect, in ctx: CGContext) -> CGRect {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let nsText = text as NSString
        let textSize = nsText.size(withAttributes: attrs)
        let padX: CGFloat = 9
        let padY: CGFloat = 4
        let pillW = textSize.width + padX * 2
        let pillH = textSize.height + padY * 2

        var x = rect.minX
        if x + pillW > bounds.maxX - 8 {
            x = bounds.maxX - pillW - 8
        }
        var y = rect.minY - pillH - 6
        if y < bounds.minY + 6 {
            y = rect.minY + 6
        }

        let pillRect = CGRect(x: max(x, 6), y: y, width: pillW, height: pillH)
        let path = CGPath(roundedRect: pillRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.76).cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        nsText.draw(at: CGPoint(x: pillRect.minX + padX, y: pillRect.minY + padY), withAttributes: attrs)
        ctx.restoreGState()
        return pillRect
    }

    private func drawFocusBrackets(around rect: CGRect, color: NSColor, in ctx: CGContext) {
        let arm = min(16, min(rect.width, rect.height) * 0.25)
        guard arm >= 5 else { return }
        let r = rect.insetBy(dx: 1, dy: 1)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(3.2)
        ctx.setLineCap(.round)

        let segments: [(CGPoint, CGPoint, CGPoint)] = [
            (CGPoint(x: r.minX, y: r.minY + arm), CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.minX + arm, y: r.minY)),
            (CGPoint(x: r.maxX - arm, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.minY + arm)),
            (CGPoint(x: r.minX, y: r.maxY - arm), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX + arm, y: r.maxY)),
            (CGPoint(x: r.maxX - arm, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY - arm))
        ]
        for (p1, c, p2) in segments {
            ctx.move(to: p1)
            ctx.addLine(to: c)
            ctx.addLine(to: p2)
        }
        ctx.strokePath()
    }

    private func drawMagnifierHUD(near pt: CGPoint, in ctx: CGContext) {
        guard let buf = capture.pixelBuffer else { return }

        let gridCount = 13 // 13×13 奇数网格，中心像素绝对居中
        let cellSize: CGFloat = 12
        let gridSize = CGFloat(gridCount) * cellSize // 156，给底部快捷键提示留出充足边距
        let infoHeight: CGFloat = 64
        let hudW = gridSize
        let hudH = gridSize + infoHeight
        let offset: CGFloat = 20

        // 自动象限避让，永不超出屏幕边缘
        var hudX = pt.x + offset
        var hudY = pt.y + offset
        if hudX + hudW > bounds.maxX - 8 { hudX = pt.x - hudW - offset }
        if hudY + hudH > bounds.maxY - 8 { hudY = pt.y - hudH - offset }
        hudX = min(max(hudX, bounds.minX + 8), bounds.maxX - hudW - 8)
        hudY = min(max(hudY, bounds.minY + 8), bounds.maxY - hudH - 8)

        let hudRect = CGRect(x: hudX, y: hudY, width: hudW, height: hudH)
        let gridRect = CGRect(x: hudX, y: hudY, width: gridSize, height: gridSize)
        let infoRect = CGRect(x: hudX, y: hudY + gridSize, width: gridSize, height: infoHeight)

        let centerPX = Int((pt.x * capture.scaleFactor).rounded())
        let centerPY = Int((pt.y * capture.scaleFactor).rounded())
        let half = gridCount / 2

        ctx.saveGState()
        let clipPath = CGPath(roundedRect: hudRect, cornerWidth: 10, cornerHeight: 10, transform: nil)
        ctx.setShadow(offset: CGSize(width: 0, height: 4), blur: 12, color: NSColor.black.withAlphaComponent(0.45).cgColor)
        ctx.setFillColor(NSColor(calibratedWhite: 0.11, alpha: 0.94).cgColor)
        ctx.addPath(clipPath)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.clip()

        // 绘制 13×13 像素块
        for row in 0..<gridCount {
            for col in 0..<gridCount {
                let sampleX = centerPX - half + col
                let sampleY = centerPY - half + row
                let c = buf.colorAt(x: sampleX, y: sampleY)
                let cellRect = CGRect(
                    x: gridRect.minX + CGFloat(col) * cellSize,
                    y: gridRect.minY + CGFloat(row) * cellSize,
                    width: cellSize,
                    height: cellSize
                )
                ctx.setFillColor(c.cgColor)
                ctx.fill(cellRect)
            }
        }

        // 网格细线
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
        ctx.setLineWidth(0.5)
        for i in 1..<gridCount {
            let pos = CGFloat(i) * cellSize
            ctx.move(to: CGPoint(x: gridRect.minX + pos, y: gridRect.minY))
            ctx.addLine(to: CGPoint(x: gridRect.minX + pos, y: gridRect.maxY))
            ctx.move(to: CGPoint(x: gridRect.minX, y: gridRect.minY + pos))
            ctx.addLine(to: CGPoint(x: gridRect.maxX, y: gridRect.minY + pos))
        }
        ctx.strokePath()

        // 中心十字准星框
        let centerCell = CGRect(
            x: gridRect.minX + CGFloat(half) * cellSize,
            y: gridRect.minY + CGFloat(half) * cellSize,
            width: cellSize,
            height: cellSize
        )
        ctx.setStrokeColor(NSColor.systemCyan.cgColor)
        ctx.setLineWidth(1.8)
        ctx.stroke(centerCell)

        // 底部信息面板
        ctx.setFillColor(NSColor(calibratedWhite: 0.10, alpha: 0.95).cgColor)
        ctx.fill(infoRect)

        let centerColor = buf.colorAt(x: centerPX, y: centerPY)
        // 色块预览
        let swatchRect = CGRect(x: infoRect.minX + 8, y: infoRect.minY + 8, width: 14, height: 14)
        ctx.setFillColor(centerColor.cgColor)
        ctx.fill(swatchRect)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.5).cgColor)
        ctx.setLineWidth(0.8)
        ctx.stroke(swatchRect)

        let colorAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        (centerColor.formatted(as: colorFormat) as NSString).draw(
            at: CGPoint(x: infoRect.minX + 27, y: infoRect.minY + 8),
            withAttributes: colorAttrs
        )

        let coordAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.75)
        ]
        ("POS: \(centerPX), \(centerPY)" as NSString).draw(
            at: CGPoint(x: infoRect.minX + 8, y: infoRect.minY + 27),
            withAttributes: coordAttrs
        )

        let hintAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9.5, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.65)
        ]
        (L10n.t("C copy color · ⇧ format · Scroll layers · Space lock", zh: "C取色 · ⇧格式 · 滚轮切层 · 空格锁") as NSString).draw(
            at: CGPoint(x: infoRect.minX + 6, y: infoRect.minY + 44),
            withAttributes: hintAttrs
        )

        ctx.restoreGState()

        // 外描边
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.28).cgColor)
        ctx.setLineWidth(1.0)
        ctx.addPath(clipPath)
        ctx.strokePath()
        ctx.restoreGState()
    }
}

/// 支持 Esc 取消与 ⌘Enter 快速提交的内联文字标注输入框
final class InlineAnnotationTextView: NSTextView {
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.isPlainEscape, !hasMarkedText() {
            onCancel?()
            return
        }
        if (event.keyCode == 36 || event.keyCode == 76) && event.modifierFlags.contains(.command) {
            onCommit?()
            return
        }
        super.keyDown(with: event)
    }
}
