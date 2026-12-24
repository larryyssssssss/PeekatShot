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
        var onTextBackgroundChanged: (RGBAColor?) -> Void
        var onBadgeBorderColorChanged: (RGBAColor) -> Void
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
    private var drawingTool: AnnotationTool = .select
    private var selectedColor: RGBAColor = AnnotationTool.defaultColor
    private var textBackgroundColor: RGBAColor?
    private var textBackgroundWell: NSColorWell?
    private var transparentBackgroundButton: ActionButton?
    private var badgeBorderColor: RGBAColor?
    private var selectedLineWidth: CGFloat = 3.5
    private var isFilled: Bool = false
    private var mosaicStyle: MosaicStyle = .pixelate

    private let mainBarContainer = NSVisualEffectView()
    private let subBarContainer = NSVisualEffectView()
    private let hoverTipContainer = NSView()
    private let hoverTipLabel = NSTextField(labelWithString: "")

    private var toolButtons: [AnnotationTool: ActionButton] = [:]
    private var moreToolsButton: ActionButton?
    private var undoButton: ActionButton!
    private var redoButton: ActionButton!
    private var colorButtons: [(RGBAColor, ColorSwatchButton)] = []
    private var customColorWell: NSColorWell?
    private var widthButtons: [(CGFloat, ActionButton)] = []
    private var fillToggleButton: ActionButton?
    private var shapeButtons: [AnnotationTool: ActionButton] = [:]
    private var mosaicButtons: [MosaicStyle: ActionButton] = [:]
    private let quickMosaicStyles: [MosaicStyle] = [.pixelate, .blur, .cat, .paw, .blossom, .star]
    private var moreMosaicButton: ActionButton?
    private var mosaicPopover: NSPopover?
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

    static let tipReserveHeight: CGFloat = 30
    static let mainBarHeight: CGFloat = 48
    static let subBarHeight: CGFloat = 44
    static let barSpacing: CGFloat = 6

    override var isFlipped: Bool { true }

    private var computedMainWidth: CGFloat {
        let extraCount =
            (callbacks.onTranslate != nil ? 1 : 0) +
            (callbacks.onAskAI != nil ? 1 : 0) +
            (callbacks.onScrollCapture != nil ? 1 : 0) +
            (callbacks.onRecordRegion != nil ? 1 : 0)
        // 8 高频标注 + 2 撤销重做 + 6 固定动作（OCR/更多/保存/贴图/取消/复制）+ 可选扩展动作
        let totalButtons = 8 + 2 + 6 + extraCount
        return CGFloat(totalButtons) * 38.0 + 34.0
    }

    var preferredSize: CGSize {
        let w = computedMainWidth
        let hasSubBar = selectedTool != .select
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
        refreshToolHighlight()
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

    private static let toolbarBadgeFontSize: CGFloat = 15

    private static let woodenPencilIcon: NSImage? = {
        let folder = "ToolbarIcons"
        let url = Bundle.main.url(forResource: "wood-pencil", withExtension: "png", subdirectory: folder)
            ?? Bundle.module.url(forResource: "wood-pencil", withExtension: "png", subdirectory: folder)
        guard let url, let image = NSImage(contentsOf: url) else { return nil }
        image.size = NSSize(width: 23, height: 23)
        image.isTemplate = false
        return image
    }()

    private func buildMainBar() {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false

        // 按工作流 4 分区排布：① 高频标注 → ② 撤销重做 → ③ AI/扩展能力（低频收进更多 ⋯） → ④ 最终交付
        let drawingTools: [(AnnotationTool, String, NSColor, String)] = [
            (.rectangle, "rectangle", .systemOrange, L10n.t("Shapes · Choose rectangle or ellipse (1 / 2)", zh: "形状 · 点开切换方框或椭圆 (1 / 2)")),
            (.arrow, "arrow.up.right", .systemOrange, L10n.t("Arrow (3)", zh: "箭头标注 (3)")),
            (.pen, "pencil", NSColor(srgbRed: 0.84, green: 0.75, blue: 0.63, alpha: 1), L10n.t("Pen · Draw across text to underline · Hold ⌥ for freehand (4)", zh: "画笔 · 贴着文字横划可对齐 · 按住 ⌥ 自由手绘 (4)")),
            (.highlighter, "paintbrush.fill", .systemYellow, L10n.t("Highlighter · Drag over text · Hold ⌥ for freehand (5)", zh: "荧光笔 · 可跨行标记文字 · 按住 ⌥ 自由手绘 (5)")),
            (.text, "t.square", .systemCyan, L10n.t("Text — Double-click existing text to edit (7)", zh: "输入文字 — 双击已有文字可重编 (7)")),
            (.mosaic, "checkerboard.rectangle", .systemPurple, L10n.t("Mosaic & Auto Redact (6 / X)", zh: "马赛克与自动打码 (6 / X)")),
            (.stepNumber, "1.circle", .systemMint, L10n.t("Numbered Steps (8)", zh: "序号步骤标 (8)")),
            (.eraser, "eraser", .systemPink, L10n.t("Erase parts of annotations (E)", zh: "橡皮擦 · 擦掉部分标注 (E)"))
        ]

        for (tool, symbol, tint, tip) in drawingTools {
            let btn = makeIconButton(symbol: symbol, tooltip: tip, tint: tint) { [weak self] in
                self?.toggleTool(tool == .rectangle ? AppSettings.shared.lastShapeTool : tool)
            }
            if tool == .pen, let icon = Self.woodenPencilIcon {
                btn.image = icon
            }
            btn.setAccessibilityLabel(tool.label)
            toolButtons[tool] = btn
            stack.addArrangedSubview(btn)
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
            let aiBtn = makeTextBadgeButton(text: "AI", tooltip: L10n.t("Ask AI about the screenshot (A)", zh: "向 AI 提问 — 发送截图并追问，支持会话清单 (A)"), tint: NSColor.systemPurple, fontSize: Self.toolbarBadgeFontSize) {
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

        let ocrBtn = makeTextBadgeButton(text: "OCR", tooltip: L10n.t("O OCR · ⇧O Copy text only", zh: "O 识字 / 转表格 · ⇧O 只复制文字"), tint: NSColor.systemCyan, fontSize: Self.toolbarBadgeFontSize) { [weak self] in
            self?.callbacks.onOCR()
        }
        stack.addArrangedSubview(ocrBtn)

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

        let moreTitle = L10n.t("More Tools (Spotlight / Ruler / QR / Studio)", zh: "更多工具（聚光灯 / 标尺 / 二维码 / 美化）")
        let moreBtn = makeIconButton(symbol: "ellipsis", tooltip: moreTitle, tint: .white) { [weak self] in
            self?.showMoreToolsMenu()
        }
        moreBtn.setAccessibilityLabel(moreTitle)
        moreToolsButton = moreBtn
        stack.addArrangedSubview(moreBtn)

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
        mosaicPopover?.close()
        mosaicPopover = nil
        subBarContainer.subviews.forEach { $0.removeFromSuperview() }
        colorButtons.removeAll()
        customColorWell = nil
        textBackgroundWell = nil
        transparentBackgroundButton = nil
        widthButtons.removeAll()
        fillToggleButton = nil
        shapeButtons.removeAll()
        mosaicButtons.removeAll()
        moreMosaicButton = nil
        stepBadgeLabel = nil

        guard selectedTool != .select else {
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

        if selectedTool == .rectangle || selectedTool == .ellipse {
            let shapes: [AnnotationTool] = [.rectangle, .ellipse]
            for shape in shapes {
                let title = shape == .rectangle ? L10n.t("Rectangle", zh: "方框") : shape.label
                let button = makeIconButton(symbol: shapeSymbol(for: shape), tooltip: title, tint: .systemOrange, side: 30) { [weak self] in
                    guard let self, self.drawingTool != shape || self.selectedTool != shape else { return }
                    self.callbacks.onSelectTool(shape)
                }
                button.setAccessibilityLabel(title)
                shapeButtons[shape] = button
                stack.addArrangedSubview(button)
            }
            stack.addArrangedSubview(makeDivider(height: 18))
        }

        for (idx, width) in selectedTool.widths.enumerated() {
            let dotSize: CGFloat = CGFloat(7 + idx * 3)
            let tip: String
            switch selectedTool {
            case .eraser: tip = L10n.t("Eraser diameter \(Int(width)) pt", zh: "橡皮擦直径 \(Int(width)) pt")
            case .text: tip = L10n.t("Font size \(Int(14 + width * 2.2))", zh: "字号 \(Int(14 + width * 2.2))")
            case .stepNumber: tip = L10n.t("Badge diameter \(Int(width * 2)) pt", zh: "序号直径 \(Int(width * 2)) pt")
            case .mosaic: tip = L10n.t("Mosaic size \(idx + 1)", zh: "马赛克尺寸 \(idx + 1) 档")
            case .highlighter: tip = L10n.t("Highlighter thickness \(Int(width)) pt", zh: "荧光笔宽度 \(Int(width)) pt")
            default: tip = L10n.t("Stroke width \(width.formatted()) pt", zh: "线条粗细 \(width.formatted()) pt")
            }
            let btn = ActionButton(frame: NSRect(x: 0, y: 0, width: 28, height: 28), onTap: { [weak self] in
                self?.selectedLineWidth = width
                self?.refreshSubBarSelection()
                self?.callbacks.onLineWidthChanged(width)
            }, onHover: { [weak self] button, entered in
                if entered { self?.showHoverTip(tip, above: button) } else { self?.hideHoverTip() }
            })
            btn.isBordered = false
            btn.setAccessibilityLabel(tip)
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
            dot.layer?.cornerRadius = selectedTool == .mosaic ? 2 : dotSize / 2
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

        if selectedTool == .rectangle || selectedTool == .ellipse || selectedTool == .stepNumber {
            stack.addArrangedSubview(makeDivider(height: 18))
            let toggle = ActionButton(frame: .zero, onTap: { [weak self] in
                guard let self else { return }
                self.isFilled.toggle()
                self.refreshSubBarSelection()
                self.callbacks.onFilledChanged(self.isFilled)
            }, onHover: { [weak self] button, entered in
                if entered, let self {
                    let tip = self.selectedTool == .stepNumber
                        ? L10n.t("Toggle badge outline", zh: "切换序号描边")
                        : L10n.t("Toggle outline or solid fill", zh: "切换空心描边 / 实心填充")
                    self.showHoverTip(tip, above: button)
                } else { self?.hideHoverTip() }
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
            var insertIndex = 0
            if let onAutoRedact = callbacks.onAutoRedact {
                let redactTip = L10n.t("Auto Redact Sensitive Info (X)", zh: "一键自动打码 (X)")
                let redactBtn = makeIconButton(symbol: "eye.slash.fill", tooltip: redactTip, tint: .systemYellow, side: 32) {
                    onAutoRedact()
                }
                redactBtn.setAccessibilityLabel(redactTip)
                stack.insertArrangedSubview(redactBtn, at: insertIndex)
                insertIndex += 1
                stack.insertArrangedSubview(makeDivider(height: 18), at: insertIndex)
                insertIndex += 1
            }
            for style in quickMosaicStyles {
                let button = makeIconButton(symbol: "checkerboard.rectangle", tooltip: style.label, tint: .white, side: 34) { [weak self] in
                    self?.chooseMosaicStyle(style)
                }
                button.setAccessibilityLabel(style.label)
                button.image = Self.mosaicSwatch(style)
                mosaicButtons[style] = button
                stack.insertArrangedSubview(button, at: insertIndex)
                insertIndex += 1
            }
            let title = L10n.t("More stickers", zh: "更多贴纸")
            let more = makeIconButton(symbol: "ellipsis", tooltip: title, tint: .white, side: 34) { [weak self] in
                self?.showMosaicPicker()
            }
            more.setAccessibilityLabel(title)
            moreMosaicButton = more
            stack.insertArrangedSubview(more, at: insertIndex)
            insertIndex += 1
            stack.insertArrangedSubview(makeDivider(height: 18), at: insertIndex)
        }

        if selectedTool != .mosaic && selectedTool != .eraser {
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

        if selectedTool == .text {
            stack.addArrangedSubview(makeDivider(height: 18))
            let label = NSTextField(labelWithString: L10n.t("Background", zh: "底色"))
            label.font = .systemFont(ofSize: 12)
            label.textColor = .white
            stack.addArrangedSubview(label)

            let title = L10n.t("Clear", zh: "透明")
            let clear = makeTextBadgeButton(text: title, tooltip: L10n.t("Transparent text background", zh: "文字底色设为透明"),
                                            tint: .white) { [weak self] in
                self?.setTextBackground(nil)
            }
            clear.setAccessibilityLabel(title)
            transparentBackgroundButton = clear
            stack.addArrangedSubview(clear)

            let well = NSColorWell(style: .minimal)
            well.toolTip = L10n.t("Choose a text background color", zh: "选择文字底色")
            well.setAccessibilityLabel(well.toolTip)
            well.target = self
            well.action = #selector(handleTextBackgroundChanged(_:))
            well.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                well.widthAnchor.constraint(equalToConstant: 26),
                well.heightAnchor.constraint(equalToConstant: 26)
            ])
            textBackgroundWell = well
            stack.addArrangedSubview(well)
        }

        if selectedTool == .stepNumber {
            let rim = NSColorWell(style: .minimal)
            rim.color = badgeBorderColor.flatMap { NSColor(cgColor: $0.cgColor) } ?? .white
            rim.toolTip = L10n.t("Badge outline color", zh: "序号描边颜色")
            rim.target = self
            rim.action = #selector(handleBadgeBorderColorChanged(_:))
            rim.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                rim.widthAnchor.constraint(equalToConstant: 26),
                rim.heightAnchor.constraint(equalToConstant: 26)
            ])
            stack.addArrangedSubview(rim)
            stack.addArrangedSubview(makeDivider(height: 18))
            let badge = NSTextField(labelWithString: L10n.t("Next #1", zh: "下一序号 #1"))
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

    func setTool(_ tool: AnnotationTool, color: RGBAColor = AnnotationTool.defaultColor,
                 width: CGFloat? = nil, filled: Bool = false, style: MosaicStyle = .pixelate,
                 borderColor: RGBAColor? = nil, textBackground: RGBAColor? = nil) {
        if (tool == .rectangle || tool == .ellipse) && tool != drawingTool {
            AppSettings.shared.lastShapeTool = tool
        }
        drawingTool = tool
        badgeBorderColor = borderColor
        textBackgroundColor = textBackground
        show(tool: tool, color: color, width: width ?? tool.defaultWidth, filled: filled, style: style)
    }

    func showSelection(_ item: AnnotationItem, scale: CGFloat) {
        badgeBorderColor = item.stepBorderColor
        textBackgroundColor = item.textBackgroundColor
        let width: CGFloat
        switch item.tool {
        case .text: width = (item.fontSize / scale - 14) / 2.2
        case .stepNumber: width = item.badgeRadius / scale
        case .highlighter: width = item.markerHeight / scale
        case .mosaic: width = item.mosaicPatternSize.map { $0 / scale } ?? item.tool.defaultWidth
        case .spotlight: width = (item.spotlightOutlineWidth ?? 1.5) / scale
        default: width = item.lineWidth / scale
        }
        let color = item.tool == .spotlight && item.spotlightOutlineWidth == nil
            ? RGBAColor(r: 255, g: 255, b: 255) : item.color
        show(tool: item.tool, color: color, width: width,
             filled: item.tool == .stepNumber ? item.stepBorderHidden == true : item.isFilled, style: item.mosaicStyle)
    }

    private func show(tool: AnnotationTool, color: RGBAColor, width: CGFloat, filled: Bool, style: MosaicStyle) {
        selectedTool = tool
        selectedColor = color
        selectedLineWidth = width
        isFilled = filled
        mosaicStyle = style
        refreshToolHighlight()
        rebuildSubBar()
        updateLayout()
    }

    @objc private func handleCustomColorWellChanged(_ sender: NSColorWell) {
        guard let rgba = rgbaColor(from: sender) else { return }
        selectedColor = rgba
        refreshSubBarSelection()
        callbacks.onColorChanged(rgba)
    }

    @objc private func handleTextBackgroundChanged(_ sender: NSColorWell) {
        guard let color = rgbaColor(from: sender) else { return }
        setTextBackground(color)
    }

    private func setTextBackground(_ color: RGBAColor?) {
        textBackgroundColor = color
        refreshSubBarSelection()
        callbacks.onTextBackgroundChanged(color)
    }

    @objc private func handleBadgeBorderColorChanged(_ sender: NSColorWell) {
        guard let rgba = rgbaColor(from: sender) else { return }
        badgeBorderColor = rgba
        callbacks.onBadgeBorderColorChanged(rgba)
    }

    private func rgbaColor(from well: NSColorWell) -> RGBAColor? {
        guard let srgb = well.color.usingColorSpace(.sRGB) else { return nil }
        return RGBAColor(
            r: UInt8(min(max(srgb.redComponent * 255, 0), 255).rounded()),
            g: UInt8(min(max(srgb.greenComponent * 255, 0), 255).rounded()),
            b: UInt8(min(max(srgb.blueComponent * 255, 0), 255).rounded()),
            a: 255
        )
    }

    func updateUndoRedo(canUndo: Bool, canRedo: Bool) {
        undoButton.isEnabled = canUndo
        undoButton.alphaValue = canUndo ? 1.0 : 0.35
        redoButton.isEnabled = canRedo
        redoButton.alphaValue = canRedo ? 1.0 : 0.35
    }

    func updateNextStepNumber(_ nextNum: Int) {
        stepBadgeLabel?.stringValue = L10n.t("Next #\(nextNum)", zh: "下一序号 #\(nextNum)")
    }

    private func toggleTool(_ tool: AnnotationTool) {
        let next: AnnotationTool = (drawingTool == tool && selectedTool == tool) ? .select : tool
        callbacks.onSelectTool(next)
    }

    private func showMoreToolsMenu() {
        guard let anchor = moreToolsButton else { return }
        hideHoverTip()
        let menu = NSMenu()
        let spotlight = NSMenuItem(title: L10n.t("Spotlight (9)", zh: "聚光灯聚焦 (9)"), action: #selector(handleMoreSpotlight), keyEquivalent: "")
        spotlight.image = NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: nil)
        spotlight.state = selectedTool == .spotlight ? .on : .off
        spotlight.target = self
        menu.addItem(spotlight)

        let ruler = NSMenuItem(title: L10n.t("Pixel Ruler (M)", zh: "像素标尺 (M)"), action: #selector(handleMoreRuler), keyEquivalent: "")
        ruler.image = NSImage(systemSymbolName: "ruler", accessibilityDescription: nil)
        ruler.state = selectedTool == .ruler ? .on : .off
        ruler.target = self
        menu.addItem(ruler)

        menu.addItem(.separator())

        let qr = NSMenuItem(title: L10n.t("Scan QR Code (Q)", zh: "识别二维码 / 条形码 (Q)"), action: #selector(handleMoreQRCode), keyEquivalent: "")
        qr.image = NSImage(systemSymbolName: "qrcode.viewfinder", accessibilityDescription: nil)
        qr.target = self
        menu.addItem(qr)

        let beautify = NSMenuItem(title: L10n.t("Screenshot Studio (B)", zh: "截图美化与水印 (B)"), action: #selector(handleMoreBeautify), keyEquivalent: "")
        beautify.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
        beautify.target = self
        menu.addItem(beautify)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.maxY + 4), in: anchor)
    }

    @objc private func handleMoreSpotlight() { toggleTool(.spotlight) }
    @objc private func handleMoreRuler() { toggleTool(.ruler) }
    @objc private func handleMoreQRCode() { callbacks.onQRCode() }
    @objc private func handleMoreBeautify() { callbacks.onBeautify() }

    private func shapeSymbol(for tool: AnnotationTool) -> String {
        tool == .ellipse ? "circle" : "rectangle"
    }

    private func refreshToolHighlight() {
        for (tool, button) in toolButtons {
            if tool == .rectangle {
                let shape = selectedTool == .ellipse || selectedTool == .rectangle
                    ? selectedTool : AppSettings.shared.lastShapeTool
                let label = shape == .ellipse ? L10n.t("Shapes · Ellipse", zh: "形状 · 椭圆")
                    : L10n.t("Shapes · Rectangle", zh: "形状 · 方框")
                button.image = Self.toolbarSymbol(shapeSymbol(for: shape), label: label)
                button.setAccessibilityLabel(label)
            }
            updateToolHighlight(button, selected: tool == selectedTool || (tool == .rectangle && selectedTool == .ellipse))
        }
        if let moreBtn = moreToolsButton {
            updateToolHighlight(moreBtn, selected: selectedTool == .spotlight || selectedTool == .ruler)
        }
    }

    private func updateToolHighlight(_ button: ActionButton, selected: Bool) {
        let tint = button.contentTintColor ?? .white
        button.isActiveStyle = selected
        button.layer?.backgroundColor = selected ? tint.withAlphaComponent(0.20).cgColor : NSColor.clear.cgColor
        button.layer?.borderColor = tint.withAlphaComponent(0.65).cgColor
        button.layer?.borderWidth = selected ? 1 : 0
    }

    private func refreshSubBarSelection() {
        for (shape, button) in shapeButtons {
            updateToolHighlight(button, selected: shape == selectedTool)
        }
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
        if let well = textBackgroundWell {
            well.color = textBackgroundColor.flatMap { NSColor(cgColor: $0.cgColor) } ?? .white
        }
        if let button = transparentBackgroundButton {
            button.isActiveStyle = textBackgroundColor == nil
            button.baseBackground = NSColor.white.withAlphaComponent(0.16)
            button.layer?.backgroundColor = (button.isActiveStyle
                ? NSColor.controlAccentColor.withAlphaComponent(0.85)
                : button.baseBackground).cgColor
        }
        if let fillBtn = fillToggleButton {
            if selectedTool == .stepNumber {
                fillBtn.title = isFilled ? L10n.t("No rim", zh: "无描边") : L10n.t("Rim", zh: "描边")
            } else {
                fillBtn.title = isFilled ? L10n.t("Solid", zh: "实心") : L10n.t("Outline", zh: "描边")
            }
            fillBtn.layer?.backgroundColor = isFilled
                ? NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor
                : NSColor.white.withAlphaComponent(0.16).cgColor
        }
        for (style, button) in mosaicButtons {
            let active = style == mosaicStyle
            button.isActiveStyle = active
            button.layer?.backgroundColor = active ? NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor : NSColor.clear.cgColor
        }
        if let more = moreMosaicButton {
            let active = !quickMosaicStyles.contains(mosaicStyle)
            more.isActiveStyle = active
            more.layer?.backgroundColor = active ? NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor : NSColor.clear.cgColor
            more.image = active ? Self.mosaicSwatch(mosaicStyle) : Self.toolbarSymbol("ellipsis", label: nil)
            more.setAccessibilityValue(active ? mosaicStyle.label : nil)
        }
    }

    private func chooseMosaicStyle(_ style: MosaicStyle) {
        mosaicPopover?.close()
        guard mosaicStyle != style else { return }
        mosaicStyle = style
        refreshSubBarSelection()
        callbacks.onMosaicStyleChanged(style)
    }

    @discardableResult
    func dismissMosaicPicker() -> Bool {
        guard let mosaicPopover, mosaicPopover.isShown else { return false }
        mosaicPopover.close()
        self.mosaicPopover = nil
        return true
    }

    private func showMosaicPicker() {
        guard let anchor = moreMosaicButton, anchor.window != nil else { return }
        if dismissMosaicPicker() { return }
        hideHoverTip()
        let styles = MosaicSticker.styles.filter { !quickMosaicStyles.contains($0) }
        let columnCount = 5
        let grid = NSGridView(views: stride(from: 0, to: styles.count, by: columnCount).map { start in
            styles[start..<min(start + columnCount, styles.count)].map { style in
                let button = ActionButton(frame: NSRect(x: 0, y: 0, width: 44, height: 38), onTap: { [weak self] in
                    self?.chooseMosaicStyle(style)
                })
                button.isBordered = false
                button.image = Self.mosaicSwatch(style)
                button.imagePosition = .imageOnly
                button.toolTip = style.label
                button.setAccessibilityLabel(style.label)
                button.wantsLayer = true
                button.layer?.cornerRadius = 7
                if style == mosaicStyle {
                    button.isActiveStyle = true
                    button.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor
                }
                button.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    button.widthAnchor.constraint(equalToConstant: 44),
                    button.heightAnchor.constraint(equalToConstant: 38)
                ])
                return button as NSView
            }
        })
        grid.columnSpacing = 4
        grid.rowSpacing = 4
        let content = NSViewController()
        let inset: CGFloat = 8
        let size = grid.fittingSize
        content.view = NSView(frame: NSRect(x: 0, y: 0, width: size.width + 2 * inset, height: size.height + 2 * inset))
        grid.frame = NSRect(origin: CGPoint(x: inset, y: inset), size: size)
        content.view.addSubview(grid)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = content
        popover.contentSize = content.view.frame.size
        mosaicPopover = popover
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
    }

    private static func mosaicSwatch(_ style: MosaicStyle) -> NSImage {
        let size = NSSize(width: 22, height: 20)
        if let background = MosaicSticker.background(for: style) {
            let icon = MosaicSticker.image(for: style).map { NSImage(cgImage: $0, size: .zero) }
            return NSImage(size: size, flipped: true) { bounds in
                NSColor(cgColor: background)?.setFill()
                NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5).fill()
                icon?.draw(in: bounds.insetBy(dx: 3, dy: 2), from: .zero, operation: .sourceOver,
                           fraction: 1, respectFlipped: true, hints: nil)
                return true
            }
        }
        return NSImage(size: size, flipped: true) { bounds in
            let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
            NSGraphicsContext.saveGraphicsState()
            outline.addClip()
            if style == .pixelate {
                let shades: [[CGFloat]] = [
                    [0.91, 0.66, 0.82, 0.70],
                    [0.71, 0.82, 0.63, 0.89],
                    [0.80, 0.67, 0.87, 0.75]
                ]
                let cellWidth = bounds.width / 4
                let cellHeight = bounds.height / 3
                for (row, tones) in shades.enumerated() {
                    for (column, tone) in tones.enumerated() {
                        NSColor(white: tone, alpha: 1).setFill()
                        NSRect(x: CGFloat(column) * cellWidth, y: CGFloat(row) * cellHeight,
                               width: cellWidth, height: cellHeight + 0.5).fill()
                    }
                }
            } else {
                NSGradient(starting: NSColor(white: 0.89, alpha: 1),
                           ending: NSColor(white: 0.65, alpha: 1))?.draw(in: bounds, angle: 35)
            }
            NSGraphicsContext.restoreGraphicsState()
            NSColor(white: 1, alpha: 0.45).setStroke()
            outline.lineWidth = 1
            outline.stroke()
            return true
        }
    }

    private func updateLayout() {
        let size = preferredSize
        frame.size = size
        mainBarContainer.frame = NSRect(x: 0, y: Self.tipReserveHeight, width: size.width, height: Self.mainBarHeight)
        if !subBarContainer.isHidden {
            let maxWidth: CGFloat = selectedTool == .stepNumber || selectedTool == .text || !shapeButtons.isEmpty ? 720 : 620
            let contentWidth = subBarContainer.subviews.first?.fittingSize.width ?? maxWidth
            let subWidth = min(size.width, min(maxWidth, contentWidth))
            subBarContainer.frame = NSRect(
                x: 0,
                y: Self.tipReserveHeight + Self.mainBarHeight + Self.barSpacing,
                width: subWidth,
                height: Self.subBarHeight
            )
        }
    }

    private static func toolbarSymbol(_ name: String, label: String?) -> NSImage? {
        // SF Symbols share a point size, but their visible shapes have different proportions and weight.
        let size: CGFloat
        switch name {
        case "translate":
            size = 13.5
        case "checkerboard.rectangle", "video.fill", "eye.slash.fill":
            size = 14.5
        case "paintbrush.fill", "pin.fill":
            size = 15
        case "arrow.up.right", "pencil", "xmark", "checkmark":
            size = 19
        case "t.square", "qrcode.viewfinder", "arrow.uturn.backward", "arrow.uturn.forward":
            size = 17
        default:
            size = 16
        }
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
        return NSImage(systemSymbolName: name, accessibilityDescription: label)?
            .withSymbolConfiguration(configuration)
    }

    private func makeIconButton(
        symbol: String,
        tooltip: String,
        tint: NSColor,
        background: NSColor = .clear,
        side: CGFloat = 36,
        action: @escaping () -> Void
    ) -> ActionButton {
        let btn = ActionButton(frame: NSRect(x: 0, y: 0, width: side, height: side), onTap: action, onHover: { [weak self] button, entered in
            if entered { self?.showHoverTip(tooltip, above: button) } else { self?.hideHoverTip() }
        })
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 8
        btn.baseBackground = background
        btn.layer?.backgroundColor = background.cgColor
        if let image = Self.toolbarSymbol(symbol, label: tooltip) {
            btn.image = image
            btn.imagePosition = .imageOnly
            btn.contentTintColor = tint
        }
        btn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            btn.widthAnchor.constraint(equalToConstant: side),
            btn.heightAnchor.constraint(equalToConstant: side)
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
        fontSize: CGFloat = 11.5,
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
                .font: NSFont.systemFont(ofSize: fontSize, weight: .bold),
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
