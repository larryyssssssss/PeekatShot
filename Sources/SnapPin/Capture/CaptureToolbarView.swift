import Foundation
import AppKit
import SnapPinCore

/// 全平铺直出悬浮工具栏：
/// - 所有标注工具与高频动作全部直接展示在主栏（不藏二级菜单），方便逐个体验
/// - 36×36 舒适大按钮 + 16pt 清晰图标 + 零延迟悬停中文浮签
/// - 文字图标采用通用 t.square ([T])，避免中文系统下显示「格式」
@MainActor
final class CaptureToolbarView: NSView {
    struct Callbacks {
        var onSelectTool: (AnnotationTool) -> Void
        var onColorChanged: (RGBAColor) -> Void
        var onLineWidthChanged: (CGFloat) -> Void
        var onFilledChanged: (Bool) -> Void
        var onMosaicStyleChanged: (MosaicStyle) -> Void
        var onUndo: () -> Void
        var onRedo: () -> Void
        var onOCR: () -> Void
        var onTranslate: (() -> Void)? = nil
        var onAskAI: (() -> Void)? = nil
        var onQRCode: () -> Void
        var onAutoRedact: (() -> Void)? = nil
        var onBeautify: () -> Void
        var onScrollCapture: (() -> Void)? = nil
        var onRecordRegion: (() -> Void)? = nil
        var onExactSize: (() -> Void)? = nil
        var onPin: () -> Void
        var onSave: () -> Void
        var onCancel: () -> Void
        var onCopy: () -> Void
    }

    private let callbacks: Callbacks

    private var selectedTool: AnnotationTool = .select
    private var selectedColor: RGBAColor = RGBAColor(r: 255, g: 59, b: 48)
    private var selectedLineWidth: CGFloat = 3.5
    private var isFilled: Bool = false
    private var mosaicStyle: MosaicStyle = .pixelate

    private let mainBarContainer = NSVisualEffectView()
    private let subBarContainer = NSVisualEffectView()
    private let hoverTipContainer = NSView()
    private let hoverTipLabel = NSTextField(labelWithString: "")

    private var toolButtons: [AnnotationTool: ActionButton] = [:]
    private var undoButton: ActionButton!
    private var redoButton: ActionButton!
    private var colorButtons: [(RGBAColor, ColorSwatchButton)] = []
    private var customColorWell: NSColorWell?
    private var widthButtons: [(CGFloat, ActionButton)] = []
    private var fillToggleButton: ActionButton?
    private var mosaicToggleButton: ActionButton?
    private var stepBadgeLabel: NSTextField?

    private let palette: [RGBAColor] = [
        RGBAColor(r: 255, g: 59, b: 48),   // 鲜红
        RGBAColor(r: 255, g: 149, b: 0),   // 亮橙
        RGBAColor(r: 255, g: 204, b: 0),   // 明黄
        RGBAColor(r: 52, g: 199, b: 89),   // 翠绿
        RGBAColor(r: 50, g: 173, b: 230),  // 天青
        RGBAColor(r: 10, g: 132, b: 255),  // 经典蓝
        RGBAColor(r: 191, g: 90, b: 242),  // 紫罗兰
        RGBAColor(r: 255, g: 255, b: 255), // 纯白
        RGBAColor(r: 28, g: 28, b: 30)     // 深墨
    ]

    private let strokeWidths: [CGFloat] = [2.0, 3.5, 6.0, 10.0]

    static let tipReserveHeight: CGFloat = 30
    static let mainBarHeight: CGFloat = 48
    static let subBarHeight: CGFloat = 44
    static let barSpacing: CGFloat = 6

    override var isFlipped: Bool { true }

    private var computedMainWidth: CGFloat {
        let extraCount =
            (callbacks.onTranslate != nil ? 1 : 0) +
            (callbacks.onAskAI != nil ? 1 : 0) +
            (callbacks.onAutoRedact != nil ? 1 : 0) +
            (callbacks.onScrollCapture != nil ? 1 : 0) +
            (callbacks.onRecordRegion != nil ? 1 : 0)
        // 10 标注 + 2 撤销重做 + 7 动作 + 可选动作
        let totalButtons = 10 + 2 + 7 + extraCount
        return CGFloat(totalButtons) * 38.0 + 34.0
    }

    var preferredSize: CGSize {
        let w = computedMainWidth
        let hasSubBar = selectedTool != .select && selectedTool != .spotlight
        let barsH = hasSubBar ? (Self.mainBarHeight + Self.barSpacing + Self.subBarHeight) : Self.mainBarHeight
        return CGSize(width: w, height: Self.tipReserveHeight + barsH)
    }

    init(callbacks: Callbacks) {
        self.callbacks = callbacks
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: Self.tipReserveHeight + Self.mainBarHeight))
        setupBars()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if mainBarContainer.frame.contains(local) {
            return super.hitTest(point)
        }
        if !subBarContainer.isHidden && subBarContainer.frame.contains(local) {
            return super.hitTest(point)
        }
        return nil
    }

    private func setupBars() {
        wantsLayer = true
        configureGlassPanel(mainBarContainer)
        configureGlassPanel(subBarContainer)
        addSubview(mainBarContainer)
        addSubview(subBarContainer)
        setupHoverTip()
        buildMainBar()
        rebuildSubBar()
        updateLayout()
    }

    private func setupHoverTip() {
        hoverTipContainer.wantsLayer = true
        hoverTipContainer.layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.94).cgColor
        hoverTipContainer.layer?.cornerRadius = 6
        hoverTipContainer.layer?.borderWidth = 0.75
        hoverTipContainer.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        hoverTipContainer.isHidden = true

        hoverTipLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        hoverTipLabel.textColor = .white
        hoverTipLabel.alignment = .center
        hoverTipContainer.addSubview(hoverTipLabel)
        addSubview(hoverTipContainer)
    }

    private func showHoverTip(_ text: String, above sourceView: NSView) {
        hoverTipLabel.stringValue = text
        hoverTipLabel.sizeToFit()
        let padX: CGFloat = 10
        let padY: CGFloat = 4
        let tipW = hoverTipLabel.frame.width + padX * 2
        let tipH = hoverTipLabel.frame.height + padY * 2

        let sourceRect = convert(sourceView.bounds, from: sourceView)
        var x = sourceRect.midX - tipW / 2
        x = min(max(x, 2), bounds.width - tipW - 2)
        let y = max(sourceRect.minY - tipH - 5, 0)

        hoverTipContainer.frame = NSRect(x: x, y: y, width: tipW, height: tipH)
        hoverTipLabel.frame = NSRect(x: padX, y: padY - 0.5, width: hoverTipLabel.frame.width, height: hoverTipLabel.frame.height)
        hoverTipContainer.isHidden = false
    }

    private func hideHoverTip() {
        hoverTipContainer.isHidden = true
    }

    private func configureGlassPanel(_ view: NSVisualEffectView) {
        view.material = .hudWindow
        view.blendingMode = .withinWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = 12
        view.layer?.masksToBounds = true
        view.layer?.borderWidth = 0.75
        view.layer?.borderColor = NSColor.white.withAlphaComponent(0.2).cgColor
        view.appearance = NSAppearance(named: .darkAqua)
    }

    private func buildMainBar() {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false

        // 按工作流 4 分区排布：① 高频标注 → ② 撤销重做 → ③ AI/扩展能力 → ④ 最终交付（最右主操作）
        let drawingTools: [(AnnotationTool, String, String)] = [
            (.rectangle,   "rectangle",              L10n.t("Rectangle (1)", zh: "矩形标注 (1)")),
            (.arrow,       "arrow.up.right",         L10n.t("Arrow (3)", zh: "箭头标注 (3)")),
            (.highlighter, "highlighter",            L10n.t("Highlighter — Snap to text lines (5)", zh: "荧光笔 — 智能对齐文字行，同色可拖拽首尾 (5)")),
            (.pen,         "pencil.tip",             L10n.t("Pen — Hold ⌥ to draw freehand (4)", zh: "画笔 — 自动拉直/对齐文字行，按住⌥纯手绘 (4)")),
            (.text,        "t.square",               L10n.t("Text — Double-click existing text to edit (7)", zh: "输入文字 — 双击已有文字可重编 (7)")),
            (.mosaic,      "checkerboard.rectangle", L10n.t("Pixelate or Blur (6)", zh: "马赛克 / 高斯模糊 (6)")),
            (.stepNumber,  "1.circle",               L10n.t("Numbered Steps (8)", zh: "序号步骤标 (8)")),
            (.ellipse,     "circle",                 L10n.t("Ellipse (2)", zh: "椭圆标注 (2)")),
            (.spotlight,   "sun.max.fill",           L10n.t("Spotlight (9)", zh: "聚光灯聚焦 (9)")),
            (.ruler,       "ruler",                  L10n.t("Pixel Ruler (M)", zh: "像素标尺测量 (M)"))
        ]

        for (tool, symbol, tip) in drawingTools {
            let btn = makeIconButton(symbol: symbol, tooltip: tip, tint: .white) { [weak self] in
                self?.toggleTool(tool)
            }
            toolButtons[tool] = btn
            stack.addArrangedSubview(btn)
        }

        if let onAutoRedact = callbacks.onAutoRedact {
            let redactBtn = makeIconButton(symbol: "eye.slash.fill", tooltip: L10n.t("X Mask · Tab Review · P Preview", zh: "X 自动打码 · Tab 复核 · P 预览"), tint: NSColor.systemYellow) {
                onAutoRedact()
            }
            stack.addArrangedSubview(redactBtn)
        }

        stack.addArrangedSubview(makeDivider())

        // ② 编辑撤销区
        undoButton = makeIconButton(symbol: "arrow.uturn.backward", tooltip: L10n.t("Undo (⌘Z)", zh: "撤销 (⌘Z)"), tint: .white) { [weak self] in
            self?.callbacks.onUndo()
        }
        redoButton = makeIconButton(symbol: "arrow.uturn.forward", tooltip: L10n.t("Redo (⌘⇧Z)", zh: "重做 (⌘⇧Z)"), tint: .white) { [weak self] in
            self?.callbacks.onRedo()
        }
        undoButton.isEnabled = false
        redoButton.isEnabled = false
        stack.addArrangedSubview(undoButton)
        stack.addArrangedSubview(redoButton)

        stack.addArrangedSubview(makeDivider())

        // ③ AI 与扩展能力区（问 AI / 翻译 / OCR 高频在前，滚动/录屏紧随，美化后置）
        if let onAskAI = callbacks.onAskAI {
            let aiBtn = makeTextBadgeButton(text: "AI", tooltip: L10n.t("Ask AI about the screenshot (A)", zh: "向 AI 提问 — 发送截图并追问，支持会话清单 (A)"), tint: NSColor.systemPurple) {
                onAskAI()
            }
            stack.addArrangedSubview(aiBtn)
        }

        if let onTranslate = callbacks.onTranslate {
            let transBtn = makeIconButton(symbol: "translate", tooltip: L10n.t("Translate with lookup and pronunciation (F)", zh: "极速翻译 — 支持划词释义与朗读 (F)"), tint: SnapPinTheme.accentNS) {
                onTranslate()
            }
            stack.addArrangedSubview(transBtn)
        }

        let ocrBtn = makeTextBadgeButton(text: "OCR", tooltip: L10n.t("O OCR · ⇧O Copy text only", zh: "O 识字 / 转表格 · ⇧O 只复制文字"), tint: NSColor.systemCyan) { [weak self] in
            self?.callbacks.onOCR()
        }
        let qrBtn = makeIconButton(symbol: "qrcode.viewfinder", tooltip: L10n.t("Scan QR Code or Barcode (Q)", zh: "识别二维码/条形码 (Q)"), tint: NSColor.systemTeal) { [weak self] in
            self?.callbacks.onQRCode()
        }
        stack.addArrangedSubview(ocrBtn)
        stack.addArrangedSubview(qrBtn)

        if let onScroll = callbacks.onScrollCapture {
            let scrollBtn = makeIconButton(symbol: "scroll", tooltip: L10n.t("Scrolling Capture — Automatic or Manual (L)", zh: "滚动长截图 — 自动/手动拼接长图 (L)"), tint: NSColor.systemMint) {
                onScroll()
            }
            stack.addArrangedSubview(scrollBtn)
        }

        if let onRecord = callbacks.onRecordRegion {
            let recBtn = makeIconButton(symbol: "video.fill", tooltip: L10n.t("Record Region as GIF or MP4 (R)", zh: "区域录屏 — 导出高清 GIF / MP4 (R)"), tint: NSColor.systemRed) {
                onRecord()
            }
            stack.addArrangedSubview(recBtn)
        }

        // 低频项「美化与水印」后置在扩展区最末位，把黄金位置留给高频功能
        let beautifyBtn = makeIconButton(symbol: "sparkles", tooltip: L10n.t("Screenshot Studio (B)", zh: "截图美化与水印工作室 (B)"), tint: NSColor.systemPurple) { [weak self] in
            self?.callbacks.onBeautify()
        }
        stack.addArrangedSubview(beautifyBtn)

        stack.addArrangedSubview(makeDivider())

        // ④ 最终交付区（保存 → 贴图 → 取消 → 完成复制，最右为视觉主按钮）
        let saveBtn = makeIconButton(symbol: "square.and.arrow.down", tooltip: L10n.t("Save to Downloads… (⌘S)", zh: "保存到下载目录... (⌘S)"), tint: .white) { [weak self] in
            self?.callbacks.onSave()
        }
        let pinBtn = makeIconButton(symbol: "pin.fill", tooltip: L10n.t("Pin to Screen (T)", zh: "贴图置顶到屏幕 (T)"), tint: NSColor.systemOrange) { [weak self] in
            self?.callbacks.onPin()
        }
        let cancelBtn = makeIconButton(symbol: "xmark", tooltip: L10n.t("Cancel Capture (Esc)", zh: "取消截屏 (Esc)"), tint: NSColor.systemRed.withAlphaComponent(0.95)) { [weak self] in
            self?.callbacks.onCancel()
        }
        let copyBtn = makeIconButton(symbol: "checkmark", tooltip: L10n.t("Copy and Finish (Return)", zh: "复制截图并完成 (Enter)"), tint: .white, background: NSColor.systemGreen) { [weak self] in
            self?.callbacks.onCopy()
        }

        stack.addArrangedSubview(saveBtn)
        stack.addArrangedSubview(pinBtn)
        stack.addArrangedSubview(cancelBtn)
        stack.addArrangedSubview(copyBtn)

        mainBarContainer.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: mainBarContainer.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: mainBarContainer.trailingAnchor),
            stack.topAnchor.constraint(equalTo: mainBarContainer.topAnchor),
            stack.bottomAnchor.constraint(equalTo: mainBarContainer.bottomAnchor)
        ])
    }

    private func rebuildSubBar() {
        subBarContainer.subviews.forEach { $0.removeFromSuperview() }
        colorButtons.removeAll()
        widthButtons.removeAll()
        fillToggleButton = nil
        mosaicToggleButton = nil
        stepBadgeLabel = nil

        guard selectedTool != .select && selectedTool != .spotlight else {
            subBarContainer.isHidden = true
            return
        }
        subBarContainer.isHidden = false

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 7
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 5, left: 12, bottom: 5, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false

        for (idx, width) in strokeWidths.enumerated() {
            let dotSize: CGFloat = CGFloat(7 + idx * 3)
            let tip = selectedTool == .text ? L10n.t("Font size \(Int(14 + width * 2.2))", zh: "字号 \(Int(14 + width * 2.2))") : L10n.t("Stroke width \(Int(width)) pt", zh: "线条粗细 \(Int(width))pt")
            let btn = ActionButton(frame: NSRect(x: 0, y: 0, width: 28, height: 28), onTap: { [weak self] in
                self?.selectedLineWidth = width
                self?.refreshSubBarSelection()
                self?.callbacks.onLineWidthChanged(width)
            }, onHover: { [weak self] button, entered in
                if entered { self?.showHoverTip(tip, above: button) } else { self?.hideHoverTip() }
            })
            btn.isBordered = false
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 7
            btn.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                btn.widthAnchor.constraint(equalToConstant: 28),
                btn.heightAnchor.constraint(equalToConstant: 28)
            ])

            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.backgroundColor = NSColor.white.cgColor
            dot.layer?.cornerRadius = dotSize / 2
            dot.translatesAutoresizingMaskIntoConstraints = false
            btn.addSubview(dot)
            NSLayoutConstraint.activate([
                dot.centerXAnchor.constraint(equalTo: btn.centerXAnchor),
                dot.centerYAnchor.constraint(equalTo: btn.centerYAnchor),
                dot.widthAnchor.constraint(equalToConstant: dotSize),
                dot.heightAnchor.constraint(equalToConstant: dotSize)
            ])
            widthButtons.append((width, btn))
            stack.addArrangedSubview(btn)
        }

        if selectedTool == .rectangle || selectedTool == .ellipse {
            stack.addArrangedSubview(makeDivider(height: 18))
            let toggle = ActionButton(frame: .zero, onTap: { [weak self] in
                guard let self else { return }
                self.isFilled.toggle()
                self.refreshSubBarSelection()
                self.callbacks.onFilledChanged(self.isFilled)
            }, onHover: { [weak self] button, entered in
                if entered { self?.showHoverTip(L10n.t("Toggle outline or solid fill", zh: "切换空心描边 / 实心填充"), above: button) } else { self?.hideHoverTip() }
            })
            toggle.isBordered = false
            toggle.wantsLayer = true
            toggle.layer?.cornerRadius = 6
            toggle.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
            toggle.contentTintColor = .white
            toggle.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                toggle.widthAnchor.constraint(equalToConstant: 52),
                toggle.heightAnchor.constraint(equalToConstant: 26)
            ])
            fillToggleButton = toggle
            stack.addArrangedSubview(toggle)
        } else if selectedTool == .mosaic {
            stack.addArrangedSubview(makeDivider(height: 18))
            let toggle = ActionButton(frame: .zero, onTap: { [weak self] in
                guard let self else { return }
                self.mosaicStyle = (self.mosaicStyle == .pixelate) ? .blur : .pixelate
                self.refreshSubBarSelection()
                self.callbacks.onMosaicStyleChanged(self.mosaicStyle)
            }, onHover: { [weak self] button, entered in
                if entered { self?.showHoverTip(L10n.t("Toggle pixelation or blur", zh: "切换像素马赛克 / 高斯模糊"), above: button) } else { self?.hideHoverTip() }
            })
            toggle.isBordered = false
            toggle.wantsLayer = true
            toggle.layer?.cornerRadius = 6
            toggle.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
            toggle.contentTintColor = .white
            toggle.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                toggle.widthAnchor.constraint(equalToConstant: 76),
                toggle.heightAnchor.constraint(equalToConstant: 26)
            ])
            mosaicToggleButton = toggle
            stack.addArrangedSubview(toggle)
        }

        if selectedTool != .mosaic {
            stack.addArrangedSubview(makeDivider(height: 18))
            for color in palette {
                let swatch = ColorSwatchButton(color: color, onTap: { [weak self] in
                    self?.selectedColor = color
                    self?.refreshSubBarSelection()
                    self?.callbacks.onColorChanged(color)
                }, onHover: { [weak self] view, entered in
                    if entered { self?.showHoverTip(L10n.t("Color \(color.hexString)", zh: "颜色 \(color.hexString)"), above: view) } else { self?.hideHoverTip() }
                })
                colorButtons.append((color, swatch))
                stack.addArrangedSubview(swatch)
            }

            let well = NSColorWell(style: .minimal)
            well.color = NSColor(cgColor: selectedColor.cgColor) ?? .systemRed
            well.toolTip = L10n.t("Choose a custom color", zh: "自定义更多颜色")
            well.target = self
            well.action = #selector(handleCustomColorWellChanged(_:))
            well.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                well.widthAnchor.constraint(equalToConstant: 26),
                well.heightAnchor.constraint(equalToConstant: 26)
            ])
            customColorWell = well
            stack.addArrangedSubview(well)
        }

        if selectedTool == .stepNumber {
            stack.addArrangedSubview(makeDivider(height: 18))
            let badge = NSTextField(labelWithString: L10n.t("Click to place a number, or drag to add a pointer", zh: "点击放置序号（拖拽带指向尖）"))
            badge.font = NSFont.systemFont(ofSize: 12)
            badge.textColor = NSColor.white.withAlphaComponent(0.8)
            stepBadgeLabel = badge
            stack.addArrangedSubview(badge)
        }

        subBarContainer.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: subBarContainer.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: subBarContainer.trailingAnchor),
            stack.topAnchor.constraint(equalTo: subBarContainer.topAnchor),
            stack.bottomAnchor.constraint(equalTo: subBarContainer.bottomAnchor)
        ])
        refreshSubBarSelection()
    }

    func setTool(_ tool: AnnotationTool, color: RGBAColor? = nil) {
        selectedTool = tool
        if let color { selectedColor = color }
        refreshToolHighlight()
        rebuildSubBar()
        updateLayout()
    }

    @objc private func handleCustomColorWellChanged(_ sender: NSColorWell) {
        guard let srgb = sender.color.usingColorSpace(.sRGB) else { return }
        let rgba = RGBAColor(
            r: UInt8(min(max(srgb.redComponent * 255, 0), 255).rounded()),
            g: UInt8(min(max(srgb.greenComponent * 255, 0), 255).rounded()),
            b: UInt8(min(max(srgb.blueComponent * 255, 0), 255).rounded()),
            a: 255
        )
        selectedColor = rgba
        refreshSubBarSelection()
        callbacks.onColorChanged(rgba)
    }

    func updateUndoRedo(canUndo: Bool, canRedo: Bool) {
        undoButton.isEnabled = canUndo
        undoButton.alphaValue = canUndo ? 1.0 : 0.35
        redoButton.isEnabled = canRedo
        redoButton.alphaValue = canRedo ? 1.0 : 0.35
    }

    func updateNextStepNumber(_ nextNum: Int) {
        stepBadgeLabel?.stringValue = L10n.t("Next number #\(nextNum) · Drag to add a pointer", zh: "下一序号 #\(nextNum)（拖拽带指向尖）")
    }

    private func toggleTool(_ tool: AnnotationTool) {
        let next: AnnotationTool = (selectedTool == tool) ? .select : tool
        setTool(next)
        callbacks.onSelectTool(next)
    }

    private func refreshToolHighlight() {
        for (tool, btn) in toolButtons {
            let active = (tool == selectedTool)
            btn.isActiveStyle = active
            btn.layer?.backgroundColor = active
                ? NSColor.controlAccentColor.withAlphaComponent(0.92).cgColor
                : NSColor.clear.cgColor
        }
    }

    private func refreshSubBarSelection() {
        for (w, btn) in widthButtons {
            let active = abs(w - selectedLineWidth) < 0.1
            btn.isActiveStyle = active
            btn.layer?.backgroundColor = active
                ? NSColor.white.withAlphaComponent(0.26).cgColor
                : NSColor.clear.cgColor
        }
        for (c, swatch) in colorButtons {
            swatch.isSelectedSwatch = (c == selectedColor)
        }
        if let well = customColorWell, let nsColor = NSColor(cgColor: selectedColor.cgColor) {
            well.color = nsColor
        }
        if let fillBtn = fillToggleButton {
            fillBtn.title = isFilled ? L10n.t("Solid", zh: "实心") : L10n.t("Outline", zh: "描边")
            fillBtn.layer?.backgroundColor = isFilled
                ? NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor
                : NSColor.white.withAlphaComponent(0.16).cgColor
        }
        if let mosaicBtn = mosaicToggleButton {
            mosaicBtn.title = (mosaicStyle == .pixelate) ? L10n.t("Pixelate", zh: "像素块") : L10n.t("Blur", zh: "高斯模糊")
            mosaicBtn.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
        }
    }

    private func updateLayout() {
        let size = preferredSize
        frame.size = size
        mainBarContainer.frame = NSRect(x: 0, y: Self.tipReserveHeight, width: size.width, height: Self.mainBarHeight)
        if !subBarContainer.isHidden {
            let subWidth: CGFloat = min(size.width, 620)
            subBarContainer.frame = NSRect(
                x: 0,
                y: Self.tipReserveHeight + Self.mainBarHeight + Self.barSpacing,
                width: subWidth,
                height: Self.subBarHeight
            )
        }
    }

    private func makeIconButton(
        symbol: String,
        tooltip: String,
        tint: NSColor,
        background: NSColor = .clear,
        action: @escaping () -> Void
    ) -> ActionButton {
        let btn = ActionButton(frame: NSRect(x: 0, y: 0, width: 36, height: 36), onTap: action, onHover: { [weak self] button, entered in
            if entered { self?.showHoverTip(tooltip, above: button) } else { self?.hideHoverTip() }
        })
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 8
        btn.baseBackground = background
        btn.layer?.backgroundColor = background.cgColor
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
            btn.image = img.withSymbolConfiguration(cfg)
            btn.imagePosition = .imageOnly
            btn.contentTintColor = tint
        }
        btn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            btn.widthAnchor.constraint(equalToConstant: 36),
            btn.heightAnchor.constraint(equalToConstant: 36)
        ])
        return btn
    }

    private func makeDivider(height: CGFloat = 22) -> NSView {
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.22).cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            line.widthAnchor.constraint(equalToConstant: 1),
            line.heightAnchor.constraint(equalToConstant: height)
        ])
        return line
    }

    private func makeTextBadgeButton(
        text: String,
        tooltip: String,
        tint: NSColor,
        action: @escaping () -> Void
    ) -> ActionButton {
        let btn = ActionButton(
            frame: NSRect(x: 0, y: 0, width: 42, height: 36),
            onTap: action,
            onHover: { [weak self] sender, hovering in
                if hovering {
                    self?.showHoverTip(tooltip, above: sender)
                } else {
                    self?.hideHoverTip()
                }
            }
        )
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 8
        btn.attributedTitle = NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .bold),
                .foregroundColor: tint
            ]
        )
        btn.toolTip = tooltip
        btn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            btn.widthAnchor.constraint(equalToConstant: 42),
            btn.heightAnchor.constraint(equalToConstant: 36)
        ])
        return btn
    }
}

/// 轻量化闭包回调按钮（默认清空 NSButton 的「按钮」标题，内置悬停高亮与浮签回调）
final class ActionButton: NSButton {
    private let onTap: () -> Void
    private let onHover: ((ActionButton, Bool) -> Void)?
    private var trackingArea: NSTrackingArea?

    var isActiveStyle: Bool = false
    var baseBackground: NSColor = .clear

    init(frame: NSRect, onTap: @escaping () -> Void, onHover: ((ActionButton, Bool) -> Void)? = nil) {
        self.onTap = onTap
        self.onHover = onHover
        super.init(frame: frame)
        self.title = ""
        self.target = self
        self.action = #selector(handleClick)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        if !isActiveStyle && baseBackground == .clear {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
        }
        onHover?(self, true)
    }

    override func mouseExited(with event: NSEvent) {
        if !isActiveStyle {
            layer?.backgroundColor = baseBackground.cgColor
        }
        onHover?(self, false)
    }

    @objc private func handleClick() { onTap() }
}

/// 成熟的双环色点控件（24×24，选中时呈现清晰外白环与内色点间距，悬停显示色值浮签）
final class ColorSwatchButton: NSView {
    private let color: RGBAColor
    private let onTap: () -> Void
    private let onHover: ((ColorSwatchButton, Bool) -> Void)?
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    var isSelectedSwatch: Bool = false {
        didSet { needsDisplay = true }
    }

    init(color: RGBAColor, onTap: @escaping () -> Void, onHover: ((ColorSwatchButton, Bool) -> Void)? = nil) {
        self.color = color
        self.onTap = onTap
        self.onHover = onHover
        super.init(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        self.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 24),
            heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
        onHover?(self, true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
        onHover?(self, false)
    }

    override func mouseDown(with event: NSEvent) { onTap() }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        if isSelectedSwatch {
            let outerRect = bounds.insetBy(dx: 1.5, dy: 1.5)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1.9)
            ctx.strokeEllipse(in: outerRect)
        } else if isHovered {
            let outerRect = bounds.insetBy(dx: 1.5, dy: 1.5)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.6).cgColor)
            ctx.setLineWidth(1.2)
            ctx.strokeEllipse(in: outerRect)
        }

        let inset: CGFloat = isSelectedSwatch ? 4.5 : (isHovered ? 3.3 : 4.0)
        let dotRect = bounds.insetBy(dx: inset, dy: inset)
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: dotRect)

        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.28).cgColor)
        ctx.setLineWidth(0.75)
        ctx.strokeEllipse(in: dotRect)
    }
}
