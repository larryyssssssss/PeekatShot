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
        case movingAnnotation(id: UUID, lastPoint: CGPoint)
        case adjustingHighlighterEnd(id: UUID, adjustLeft: Bool)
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

    private var phase: Phase = .idleHover
    private var hoverPoint: CGPoint?
    private var hoverHierarchy: [SnapCandidate] = []
    private var hoverHierarchyIndex: Int = 0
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

    private var hoveredCandidate: SnapCandidate? {
        guard !hoverHierarchy.isEmpty else { return nil }
        let idx = min(max(hoverHierarchyIndex, 0), hoverHierarchy.count - 1)
        return hoverHierarchy[idx]
    }

    private var colorFormat: ColorFormat = AppSettings.shared.defaultColorFormat
    private let document = AnnotationDocument()
    private var activeTool: AnnotationTool = .select
    private var activeColor: RGBAColor = RGBAColor(r: 255, g: 59, b: 48)
    private var toolColors: [AnnotationTool: RGBAColor] = [
        .highlighter: RGBAColor(r: 255, g: 204, b: 0), // 荧光笔默认明黄色
        .ruler:       RGBAColor(r: 10, g: 132, b: 255) // 像素标尺默认经典蓝
    ]
    private var activeLineWidth: CGFloat = 3.5
    private var activeIsFilled: Bool = false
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
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func setupToolbar() {
        let callbacks = CaptureToolbarView.Callbacks(
            onSelectTool: { [weak self] tool in
                guard let self else { return }
                self.endTextEditing(commit: true)
                self.activeTool = tool
                if let remembered = self.toolColors[tool] {
                    self.activeColor = remembered
                    self.toolbarView.setTool(tool, color: remembered)
                } else {
                    self.toolColors[tool] = self.activeColor
                }
                self.toolbarView.updateNextStepNumber(self.document.nextStepNumber)
                self.repositionToolbar()
                self.updateCursor(for: self.hoverPoint ?? .zero)
            },
            onColorChanged: { [weak self] color in
                guard let self else { return }
                self.activeColor = color
                self.toolColors[self.activeTool] = color
                self.inlineTextView?.textColor = NSColor(cgColor: color.cgColor)
            },
            onLineWidthChanged: { [weak self] width in
                self?.activeLineWidth = width
                if let tv = self?.inlineTextView {
                    tv.font = NSFont.systemFont(ofSize: self?.currentFontSize ?? 18, weight: .medium)
                }
            },
            onFilledChanged: { [weak self] filled in
                self?.activeIsFilled = filled
            },
            onMosaicStyleChanged: { [weak self] style in
                self?.activeMosaicStyle = style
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
        endTextEditing(commit: false)
        phase = .idleHover
        selectionRect = .zero
        isFocusLocked = false
        hoverHierarchyIndex = 0
        lockedAspectRatio = nil
        review.removeAll()
        scanID = nil
        preview = nil
        document.clear()
        draftAnnotation = nil
        selectedAnnotationID = nil
        textLineScanTask?.cancel()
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
                let settings = AppSettings.shared
                let prevRect = hoveredCandidate?.localRect
                hoverHierarchy = detector.detectHierarchy(
                    at: pt,
                    screenFrame: capture.screenFrame,
                    viewBounds: bounds,
                    enableWindowSnap: settings.enableWindowSnapping,
                    enableElementSnap: settings.enableElementSnapping
                )
                if hoverHierarchyIndex >= hoverHierarchy.count {
                    hoverHierarchyIndex = 0
                }
                if prevRect != nil && hoverHierarchy.first?.localRect != prevRect {
                    hoverHierarchyIndex = 0
                }
            }
            NSCursor.crosshair.set()
            needsDisplay = true

        case .editing:
            updateCursor(for: pt)

        default:
            break
        }
    }

    override func scrollWheel(with event: NSEvent) {
        // 悬停对焦态下，滚轮在「子控件 ↔ 内容区 ↔ 窗口 ↔ 全屏」层级间丝滑步进
        if case .idleHover = phase, hoverHierarchy.count > 1, abs(event.scrollingDeltaY) > 0.2 {
            let delta = event.scrollingDeltaY > 0 ? 1 : -1
            stepHierarchy(by: delta)
            return
        }
        super.scrollWheel(with: event)
    }

    private func stepHierarchy(by delta: Int) {
        guard !hoverHierarchy.isEmpty else { return }
        hoverHierarchyIndex = min(max(hoverHierarchyIndex + delta, 0), hoverHierarchy.count - 1)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        if case .idleHover = phase, !isFocusLocked {
            hoverPoint = nil
            hoverHierarchy = []
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        if preview != nil { endPreview(); return }
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt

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

            // 1. 优先检测 8 个缩放控制点
            if let handle = hitTestResizeHandle(at: pt) {
                selectedAnnotationID = nil
                toolbarView.isHidden = true
                phase = .resizingSelection(handle: handle, originalRect: selectionRect)
                needsDisplay = true
                return
            }

            // 2. 在选区内部点击：优先支持二次点选/拖拽/双击改字（当处于选择态时）
            if selectionRect.contains(pt) {
                if activeTool == .select {
                    if let hitID = document.hitTestTopmost(at: pt),
                       let hitItem = document.item(withID: hitID) {
                        selectedAnnotationID = hitID
                        // 双击已有文字标注 → 原地重编文字！
                        if event.clickCount == 2 && hitItem.tool == .text {
                            beginTextEditing(at: hitItem.startPoint, existingItem: hitItem)
                            return
                        }
                        document.beginMutatingItem()
                        phase = .movingAnnotation(id: hitID, lastPoint: pt)
                        needsDisplay = true
                        return
                    }
                    selectedAnnotationID = nil
                    // 双击选区空白处快速复制到剪贴板（经典 Snipaste 肌肉记忆）
                    if event.clickCount == 2 {
                        finishWithCopy()
                        return
                    }
                    toolbarView.isHidden = true
                    phase = .movingSelection(startPoint: pt, originalRect: selectionRect)
                } else if activeTool == .text {
                    selectedAnnotationID = nil
                    beginTextEditing(at: pt, existingItem: nil)
                } else if activeTool == .highlighter,
                          let hit = StrokeSmartSnapper.hitTestSameColorHighlighter(at: pt, color: activeColor, items: document.items) {
                    // 同色荧光笔二次点击/拖拽：直接加长或缩短原标记的左/右端，绝不叠黑！换色则走下方正常叠加
                    selectedAnnotationID = hit.id
                    document.beginMutatingItem()
                    phase = .adjustingHighlighterEnd(id: hit.id, adjustLeft: hit.adjustLeftEnd)
                    needsDisplay = true
                } else {
                    selectedAnnotationID = nil
                    beginDrawingAnnotation(at: pt)
                }
            } else {
                selectedAnnotationID = nil
                // 在选区外部点击：若无标注工具且无标注，可拖动重新框选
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

        case .movingAnnotation(let id, let lastPoint):
            let dx = clamped.x - lastPoint.x
            let dy = clamped.y - lastPoint.y
            document.translateItem(id: id, dx: dx, dy: dy)
            phase = .movingAnnotation(id: id, lastPoint: clamped)
            needsDisplay = true

        case .adjustingHighlighterEnd(let id, let adjustLeft):
            document.updateItem(id: id) { item in
                guard item.points.count == 2 else { return }
                let y = item.points[0].y
                var leftX = min(item.points[0].x, item.points[1].x)
                var rightX = max(item.points[0].x, item.points[1].x)
                if adjustLeft {
                    leftX = min(clamped.x, rightX - 8)
                } else {
                    rightX = max(clamped.x, leftX + 8)
                }
                let p0 = CGPoint(x: leftX, y: y)
                let p1 = CGPoint(x: rightX, y: y)
                item.startPoint = p0
                item.endPoint = p1
                item.points = [p0, p1]
            }
            needsDisplay = true

        default:
            break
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

            if case .regionPicker = mode {
                onComplete?(.selectedRegion(capture: capture, localRect: selectionRect))
                return
            }

            phase = .editing
            isFocusLocked = false
            hoverHierarchy = []
            showToolbar()
            scheduleBackgroundTextLineScan()
            needsDisplay = true

        case .movingSelection, .resizingSelection:
            phase = .editing
            showToolbar()
            scheduleBackgroundTextLineScan()
            needsDisplay = true

        case .drawingAnnotation:
            commitDrawingAnnotation(disableSmartSnap: event.modifierFlags.contains(.option))
            phase = .editing
            needsDisplay = true

        case .movingAnnotation, .adjustingHighlighterEnd:
            toolbarView.updateUndoRedo(canUndo: document.canUndo, canRedo: document.canRedo)
            phase = .editing
            needsDisplay = true

        default:
            break
        }
    }

    override func rightMouseDown(with event: NSEvent) {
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
        if keyCode == 53 {
            handleEscapeKey()
            return
        }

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
            if case .regionPicker = mode {
                onComplete?(.selectedRegion(capture: capture, localRect: rect))
                return
            }
            phase = .editing
            isFocusLocked = false
            hoverHierarchy = []
            showToolbar()
            scheduleBackgroundTextLineScan()
            needsDisplay = true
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

        // Tab / Shift+Tab：在悬停状态下在 子控件 / 内容区 / 窗口 / 全屏 层级间步进切换
        if keyCode == 48, case .idleHover = phase {
            stepHierarchy(by: mods.contains(.shift) ? -1 : 1)
            return
        }

        // 空格键：悬停时锁定/解锁当前智能对焦框（锁定后移动鼠标不漂移，但任意位置拖拽仍可自由框选）
        if keyCode == 49, case .idleHover = phase, hoveredCandidate != nil {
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

        // Enter（主键盘/小键盘回车）：悬停态直接截取当前吸附窗口并复制；选区态直接复制当前选区
        if keyCode == 36 || keyCode == 76 {
            if case .idleHover = phase {
                if let candidate = hoveredCandidate {
                    selectionRect = candidate.localRect
                    if case .regionPicker = mode {
                        onComplete?(.selectedRegion(capture: capture, localRect: selectionRect))
                    } else {
                        finishWithCopy()
                    }
                    return
                }
            } else if case .editing = phase {
                finishWithCopy()
                return
            }
        }

        // 悬停态按 ⌘A 全选当前屏幕
        if chars == "a" && mods.contains(.command) {
            selectionRect = bounds
            phase = .editing
            isFocusLocked = false
            hoverHierarchy = []
            showToolbar()
            needsDisplay = true
            return
        }

        guard case .editing = phase else { return }

        // Delete / Backspace：删除当前点选的单个标注（支持 ⌘Z 撤销）
        if (keyCode == 51 || keyCode == 117), let selID = selectedAnnotationID {
            if document.remove(id: selID) {
                selectedAnnotationID = nil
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
        if chars == "d" && mods.isEmpty {
            presentExactSizeDialog()
            return
        }

        // 数字键 1-9 及 M 快速切换标注工具
        if mods.isEmpty {
            let toolMap: [String: AnnotationTool] = [
                "1": .rectangle, "2": .ellipse, "3": .arrow, "4": .pen,
                "5": .highlighter, "6": .mosaic, "7": .text, "8": .stepNumber,
                "9": .spotlight, "m": .ruler
            ]
            if let mapped = toolMap[chars] {
                let next: AnnotationTool = (activeTool == mapped) ? .select : mapped
                activeTool = next
                if let remembered = toolColors[next] {
                    activeColor = remembered
                } else if next != .select {
                    toolColors[next] = activeColor
                }
                toolbarView.setTool(next, color: activeColor)
                toolbarView.updateNextStepNumber(document.nextStepNumber)
                repositionToolbar()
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
        // 悬停态按一下 Shift 切换取色器格式（HEX / RGB / HSL）
        if case .idleHover = phase, event.modifierFlags.contains(.shift), event.keyCode == 56 || event.keyCode == 60 {
            colorFormat = colorFormat.next()
            needsDisplay = true
        }
    }

    func handleEscapeKey() {
        if preview != nil { endPreview(); return }
        scanID = nil
        if inlineTextView != nil {
            endTextEditing(commit: false)
            return
        }
        // Esc 一律直接退出当前截屏操作
        onComplete?(.cancel)
    }

    // MARK: - Annotations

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
            item.endPoint = point
        }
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
        detectedTextLineRects = []
        let rect = selectionRect
        guard rect.width >= 30, rect.height >= 20 else { return }

        let pixelRect = CoordinateConverter.viewLocalToImagePixelRect(
            localRect: rect,
            scaleFactor: capture.scaleFactor,
            imagePixelWidth: capture.cgImage.width,
            imagePixelHeight: capture.cgImage.height
        )
        guard let crop = capture.cgImage.cropping(to: pixelRect) else { return }

        textLineScanTask = Task { [weak self] in
            guard let boxes = try? await OCRService.recognizeTextBoxes(in: crop, accurate: false),
                  !Task.isCancelled
            else { return }
            let localRects = boxes.map { box in
                let nr = box.normalizedRect
                return CGRect(
                    x: rect.minX + nr.minX * rect.width,
                    y: rect.minY + nr.minY * rect.height,
                    width: nr.width * rect.width,
                    height: nr.height * rect.height
                )
            }
            await MainActor.run {
                self?.detectedTextLineRects = localRects
            }
        }
    }

    private func commitDrawingAnnotation(disableSmartSnap: Bool = false) {
        guard var draft = draftAnnotation else { return }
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
            // 智能笔迹拉直与文字行精准对齐（按住 Option 可保留纯手绘波浪线）
            if !disableSmartSnap && (draft.tool == .pen || draft.tool == .highlighter) {
                let outcome = StrokeSmartSnapper.snapIfAppropriate(draft, textLineRects: detectedTextLineRects)
                draft = outcome.item
            }
            if draft.tool == .highlighter {
                document.addOrMergeSameColorHighlighter(draft)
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
        tv.backgroundColor = NSColor.black.withAlphaComponent(0.35)
        tv.textColor = NSColor(cgColor: textColor.cgColor)
        tv.insertionPointColor = .white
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
    }

    func endTextEditing(commit: Bool) {
        guard let tv = inlineTextView else { return }
        let content = tv.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let editingID = editingExistingTextID
        tv.removeFromSuperview()
        inlineTextView = nil
        editingExistingTextID = nil
        window?.makeFirstResponder(self)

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
                    fontSize: currentFontSize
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

    // MARK: - Export & Finish

    private func rememberRegion() {
        guard !CapturePrivacy.isPrivate(capture.cgImage), selectionRect.width >= 2, selectionRect.height >= 2 else { return }
        Self.recentRegion = LastCaptureRegion(displayID: capture.displayID, size: bounds.size,
                                              scale: capture.scaleFactor, rect: selectionRect)
    }

    private func exportSelectionImage() -> CGImage? {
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
            items: document.items
        )
    }

    private func finishWithCopy() {
        guard let img = exportSelectionImage() else { return }
        onComplete?(.copy(img))
    }

    private func finishWithPin() {
        guard let img = exportSelectionImage() else { return }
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
        guard let img = exportSelectionImage() else { return }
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
        let scale = capture.scaleFactor
        let curPW = Int((selectionRect.width * scale).rounded())
        let curPH = Int((selectionRect.height * scale).rounded())

        let alert = NSAlert()
        alert.messageText = L10n.t("Selection Size and Aspect Ratio", zh: "精确尺寸与长宽比锁定")
        alert.informativeText = L10n.t("Enter the width and height in pixels, or lock the aspect ratio for resizing. Current scale is \(Int(scale))×.", zh: "输入目标像素宽高，或锁定后续缩放的长宽比（当前缩放倍率 \(Int(scale))x）：")
        alert.addButton(withTitle: L10n.t("Apply", zh: "应用"))
        alert.addButton(withTitle: L10n.t("Cancel", zh: "取消"))

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 86))

        let wLabel = NSTextField(labelWithString: L10n.t("Width (px):", zh: "宽 (px):"))
        wLabel.frame = NSRect(x: 0, y: 56, width: 52, height: 22)
        let wField = NSTextField(string: "\(curPW)")
        wField.frame = NSRect(x: 54, y: 56, width: 76, height: 22)

        let hLabel = NSTextField(labelWithString: L10n.t("Height (px):", zh: "高 (px):"))
        hLabel.frame = NSRect(x: 142, y: 56, width: 52, height: 22)
        let hField = NSTextField(string: "\(curPH)")
        hField.frame = NSRect(x: 196, y: 56, width: 76, height: 22)

        let ratioLabel = NSTextField(labelWithString: L10n.t("Aspect ratio:", zh: "长宽比:"))
        ratioLabel.frame = NSRect(x: 0, y: 18, width: 52, height: 22)
        let ratioPopup = NSPopUpButton(frame: NSRect(x: 54, y: 14, width: 218, height: 26), pullsDown: false)
        let presets: [(String, CGFloat?)] = [
            (L10n.t("Unlocked", zh: "自由比例（不锁定）"), nil),
            (L10n.t("16:9 Widescreen", zh: "16:9 横屏"), 16.0 / 9.0),
            (L10n.t("4:3 Slide", zh: "4:3 幻灯片"), 4.0 / 3.0),
            (L10n.t("1:1 Square", zh: "1:1 正方形"), 1.0),
            (L10n.t("3:4 Portrait", zh: "3:4 竖图 / 小红书"), 3.0 / 4.0),
            (L10n.t("9:16 Phone", zh: "9:16 竖屏手机"), 9.0 / 16.0)
        ]
        for (title, _) in presets {
            ratioPopup.addItem(withTitle: title)
        }
        if let locked = lockedAspectRatio,
           let idx = presets.firstIndex(where: { if let r = $0.1 { return abs(r - locked) < 0.01 } else { return false } }) {
            ratioPopup.selectItem(at: idx)
        }

        container.addSubview(wLabel)
        container.addSubview(wField)
        container.addSubview(hLabel)
        container.addSubview(hField)
        container.addSubview(ratioLabel)
        container.addSubview(ratioPopup)
        alert.accessoryView = container

        if alert.runModal() == .alertFirstButtonReturn {
            let chosenRatio = presets[max(ratioPopup.indexOfSelectedItem, 0)].1
            lockedAspectRatio = chosenRatio

            let newW = CGFloat(max(Int(wField.stringValue) ?? curPW, 10)) / scale
            var newH = CGFloat(max(Int(hField.stringValue) ?? curPH, 10)) / scale
            if let r = chosenRatio {
                newH = newW / r
            }
            let updated = CGRect(origin: selectionRect.origin, size: CGSize(width: newW, height: newH))
            selectionRect = CoordinateConverter.clampRect(updated, inside: bounds)
            repositionToolbar()
            needsDisplay = true
        }
    }

    // MARK: - Toolbar Placement & Hit Testing

    private func showToolbar() {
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
        for handle in ResizeHandle.allCases {
            let c = handle.center(in: selectionRect)
            if hypot(point.x - c.x, point.y - c.y) <= hitRadius {
                return handle
            }
        }
        return nil
    }

    private func updateCursor(for point: CGPoint) {
        if !toolbarView.isHidden && toolbarView.frame.contains(point) {
            NSCursor.arrow.set()
            return
        }
        if let handle = hitTestResizeHandle(at: point) {
            switch handle {
            case .left, .right: NSCursor.resizeLeftRight.set()
            case .top, .bottom: NSCursor.resizeUpDown.set()
            default: NSCursor.crosshair.set()
            }
            return
        }
        if selectionRect.contains(point) {
            switch activeTool {
            case .select: NSCursor.openHand.set()
            case .text:   NSCursor.iBeam.set()
            default:      NSCursor.crosshair.set()
            }
        } else {
            NSCursor.arrow.set()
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
        let activeSpotlight: CGRect? = {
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
        let dimAlpha: CGFloat = (activeSpotlight != nil) ? 0.54 : 0.42
        ctx.setFillColor(NSColor.black.withAlphaComponent(dimAlpha).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        // 4. 在选区内绘制所有矢量标注与实时草稿
        if let spot = activeSpotlight, phaseKeyIsSelected {
            ctx.saveGState()
            ctx.clip(to: spot)
            var allItems = document.items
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
            if let selID = selectedAnnotationID, let selItem = document.item(withID: selID) {
                let b = selItem.boundingRect.insetBy(dx: -4, dy: -4)
                ctx.saveGState()
                ctx.setStrokeColor(NSColor.systemCyan.cgColor)
                ctx.setLineWidth(1.5)
                ctx.setLineDash(phase: 0, lengths: [5, 3])
                ctx.stroke(b)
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
                    case .content: return .systemCyan
                    case .window:  return .systemBlue
                    case .screen, .none: return .systemIndigo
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
                let levelInfo = hoverHierarchy.count > 1 ? " (\(hoverHierarchyIndex + 1)/\(hoverHierarchy.count))" : ""
                let lockTag = isFocusLocked ? L10n.t(" 🔒 Locked", zh: " 🔒已锁定") : ""
                pillText = "\(candidate.label) · \(candidate.kind.title)\(levelInfo) · \(pw) × \(ph)\(lockTag)"
            } else if lockedAspectRatio != nil {
                pillText += L10n.t(" · Aspect locked (click to resize)", zh: " · 比例锁定（点此改尺寸）")
            } else {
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
            lastDimensionPillRect = drawDimensionPill(text: pillText, above: spot, in: ctx)

            // 在编辑态绘制 8 个控制点
            if case .editing = phase {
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

        if showMagnifier, let pt = hoverPoint {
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
private final class InlineAnnotationTextView: NSTextView {
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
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
