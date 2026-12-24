import Foundation
import CoreGraphics
import CoreText

/// 水印配置（支持文字水印 / 图片 Logo 水印，支持全图斜向平铺防盗或五方位角落署名）
public struct WatermarkOptions: Equatable, Sendable {
    public enum Mode: String, CaseIterable, Identifiable, Sendable {
        case none
        case text
        case image

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .none:  return L10n.t("No Watermark", zh: "无水印")
            case .text:  return L10n.t("Text", zh: "文字水印")
            case .image: return L10n.t("Image or Logo", zh: "图片 / Logo")
            }
        }
    }

    public enum Layout: String, CaseIterable, Identifiable, Sendable {
        case tiled
        case bottomRight
        case bottomLeft
        case topRight
        case topLeft
        case center

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .tiled:       return L10n.t("Diagonal Tiles", zh: "全图斜向平铺")
            case .bottomRight: return L10n.t("Bottom Right", zh: "右下角署名")
            case .bottomLeft:  return L10n.t("Bottom Left", zh: "左下角署名")
            case .topRight:    return L10n.t("Top Right", zh: "右上角署名")
            case .topLeft:     return L10n.t("Top Left", zh: "左上角署名")
            case .center:      return L10n.t("Center", zh: "画面正中")
            }
        }
    }

    public var mode: Mode
    public var layout: Layout
    public var text: String
    public var fontSize: CGFloat
    public var opacity: CGFloat
    public var angleDegrees: CGFloat
    public var tileSpacing: CGFloat
    public var color: RGBAColor
    public var imageScale: CGFloat

    public init(
        mode: Mode = .none,
        layout: Layout = .bottomRight,
        text: String = "@PeekatShot",
        fontSize: CGFloat = 18,
        opacity: CGFloat = 0.42,
        angleDegrees: CGFloat = -28,
        tileSpacing: CGFloat = 170,
        color: RGBAColor = RGBAColor(r: 255, g: 255, b: 255),
        imageScale: CGFloat = 0.16
    ) {
        self.mode = mode
        self.layout = layout
        self.text = text
        self.fontSize = fontSize
        self.opacity = opacity
        self.angleDegrees = angleDegrees
        self.tileSpacing = tileSpacing
        self.color = color
        self.imageScale = imageScale
    }
}

/// 截图美化与水印工作室配置（对标 Xnapper / Shots.so / CleanShot X）
public struct BeautifyOptions: Equatable, Sendable {
    public enum Preset: String, CaseIterable, Identifiable, Sendable {
        case slateDark
        case ocean
        case aurora
        case mint
        case sunset
        case warmGold
        case minimalLight
        case transparent

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .slateDark:    return L10n.t("Obsidian", zh: "暗夜曜石")
            case .ocean:        return L10n.t("Sea Blue", zh: "静谧海盐")
            case .aurora:       return L10n.t("Aurora", zh: "微光蓝灰")
            case .mint:         return L10n.t("Forest Mist", zh: "森系雾绿")
            case .sunset:       return L10n.t("Peach", zh: "暮色暖桃")
            case .warmGold:     return L10n.t("Amber", zh: "焦糖琥珀")
            case .minimalLight: return L10n.t("Cloud White", zh: "极简云白")
            case .transparent:  return L10n.t("Clear", zh: "透明阴影")
            }
        }

        /// 低饱和高级 Apple / Shots.so 质感渐变色板（告别廉价高饱和霓虹紫）
        public var gradientColors: (RGBAColor, RGBAColor) {
            switch self {
            case .slateDark:    return (RGBAColor(r: 20, g: 24, b: 33), RGBAColor(r: 44, g: 52, b: 68))
            case .ocean:        return (RGBAColor(r: 28, g: 63, b: 110), RGBAColor(r: 78, g: 138, b: 184))
            case .aurora:       return (RGBAColor(r: 68, g: 88, b: 148), RGBAColor(r: 132, g: 116, b: 178))
            case .mint:         return (RGBAColor(r: 34, g: 94, b: 96), RGBAColor(r: 92, g: 164, b: 158))
            case .sunset:       return (RGBAColor(r: 214, g: 114, b: 106), RGBAColor(r: 240, g: 178, b: 132))
            case .warmGold:     return (RGBAColor(r: 164, g: 104, b: 62), RGBAColor(r: 224, g: 174, b: 116))
            case .minimalLight: return (RGBAColor(r: 244, g: 246, b: 250), RGBAColor(r: 226, g: 232, b: 240))
            case .transparent:  return (RGBAColor(r: 0, g: 0, b: 0, a: 0), RGBAColor(r: 0, g: 0, b: 0, a: 0))
            }
        }
    }

    public enum FrameStyle: String, CaseIterable, Identifiable, Sendable {
        case glassBorder
        case none
        case macOSChrome

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .glassBorder: return L10n.t("Glass Border", zh: "玻璃描边")
            case .none:        return L10n.t("Borderless", zh: "极简无框")
            case .macOSChrome: return L10n.t("macOS Window", zh: "macOS 窗口")
            }
        }
    }

    public enum AspectRatio: String, CaseIterable, Identifiable, Sendable {
        case auto
        case ratio16x9
        case ratio4x3
        case ratio1x1
        case ratio3x4

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .auto:      return L10n.t("Original", zh: "自适应")
            case .ratio16x9: return L10n.t("16:9 Widescreen", zh: "16:9 横屏")
            case .ratio4x3:  return L10n.t("4:3 Slide", zh: "4:3 幻灯片")
            case .ratio1x1:  return L10n.t("1:1 Square", zh: "1:1 方图")
            case .ratio3x4:  return L10n.t("3:4 Portrait", zh: "3:4 小红书")
            }
        }

        public var numericRatio: CGFloat? {
            switch self {
            case .auto:      return nil
            case .ratio16x9: return 16.0 / 9.0
            case .ratio4x3:  return 4.0 / 3.0
            case .ratio1x1:  return 1.0
            case .ratio3x4:  return 3.0 / 4.0
            }
        }
    }

    public var preset: Preset
    public var frameStyle: FrameStyle
    public var windowTitle: String
    public var padding: CGFloat
    public var cornerRadius: CGFloat
    public var shadowRadius: CGFloat
    public var showWindowChrome: Bool {
        get { frameStyle == .macOSChrome }
        set { frameStyle = newValue ? .macOSChrome : .glassBorder }
    }
    public var aspectRatio: AspectRatio
    public var watermark: WatermarkOptions

    public init(
        preset: Preset = .slateDark,
        frameStyle: FrameStyle = .glassBorder,
        windowTitle: String = "",
        padding: CGFloat = 52,
        cornerRadius: CGFloat = 16,
        shadowRadius: CGFloat = 32,
        showWindowChrome: Bool? = nil,
        aspectRatio: AspectRatio = .auto,
        watermark: WatermarkOptions = WatermarkOptions()
    ) {
        self.preset = preset
        if let showWindowChrome {
            self.frameStyle = showWindowChrome ? .macOSChrome : frameStyle
        } else {
            self.frameStyle = frameStyle
        }
        self.windowTitle = windowTitle
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.shadowRadius = shadowRadius
        self.aspectRatio = aspectRatio
        self.watermark = watermark
    }
}

/// 纯 CoreGraphics 高清截图美化与水印渲染引擎
public enum BeautifyRenderer {
    public static func render(
        source: CGImage,
        options: BeautifyOptions,
        watermarkImage: CGImage? = nil
    ) -> CGImage? {
        let srcW = CGFloat(source.width)
        let srcH = CGFloat(source.height)
        guard srcW > 0, srcH > 0 else { return nil }

        let scaleFactor: CGFloat = max(min(srcW / 600.0, 2.5), 1.0)
        let pad = options.padding * scaleFactor
        let glassBezel: CGFloat = options.frameStyle == .glassBorder ? (7.0 * scaleFactor) : 0
        let chromeH: CGFloat = options.frameStyle == .macOSChrome ? (28.0 * scaleFactor) : 0
        let cardW = srcW
        let cardH = srcH + chromeH

        var canvasW = cardW + (pad + glassBezel) * 2
        var canvasH = cardH + (pad + glassBezel) * 2

        if let targetRatio = options.aspectRatio.numericRatio {
            let currentRatio = canvasW / max(canvasH, 1)
            if currentRatio < targetRatio {
                canvasW = canvasH * targetRatio
            } else {
                canvasH = canvasW / targetRatio
            }
        }

        let outW = max(Int(canvasW.rounded()), 1)
        let outH = max(Int(canvasH.rounded()), 1)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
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

        let canvasRect = CGRect(x: 0, y: 0, width: CGFloat(outW), height: CGFloat(outH))

        // 1. 柔和双色渐变 + 微妙径向柔光（消除生硬单调平板感）
        if options.preset != .transparent {
            let (c1, c2) = options.preset.gradientColors
            if let gradient = CGGradient(colorsSpace: colorSpace, colors: [c1.cgColor, c2.cgColor] as CFArray, locations: [0.0, 1.0]) {
                ctx.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: canvasRect.height),
                    end: CGPoint(x: canvasRect.width, y: 0),
                    options: []
                )
            }
            // 顶部柔光高光层
            let glowColors = [
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14),
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.0)
            ] as CFArray
            if let radial = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
                let glowCenter = CGPoint(x: canvasRect.width * 0.25, y: canvasRect.height * 0.85)
                ctx.drawRadialGradient(
                    radial,
                    startCenter: glowCenter,
                    startRadius: 0,
                    endCenter: glowCenter,
                    endRadius: max(canvasRect.width, canvasRect.height) * 0.72,
                    options: []
                )
            }
        }

        // 2. 卡片位置居中
        let cardX = (CGFloat(outW) - cardW) * 0.5
        let cardY = (CGFloat(outH) - cardH) * 0.5
        let cardRect = CGRect(x: cardX, y: cardY, width: cardW, height: cardH)
        let radius = min(options.cornerRadius * scaleFactor, min(cardW, cardH) * 0.35)
        let cardPath = CGPath(roundedRect: cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        // 3. 物理双层柔和阴影（远距弥散 + 近距贴合）
        let shadowTargetRect = glassBezel > 0 ? cardRect.insetBy(dx: -glassBezel, dy: -glassBezel) : cardRect
        let shadowRadiusOut = glassBezel > 0 ? (radius + glassBezel * 0.8) : radius
        let shadowPath = CGPath(roundedRect: shadowTargetRect, cornerWidth: shadowRadiusOut, cornerHeight: shadowRadiusOut, transform: nil)

        if options.shadowRadius > 0.5 {
            // 远距柔光弥散阴影
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -options.shadowRadius * 0.42 * scaleFactor),
                blur: options.shadowRadius * 1.15 * scaleFactor,
                color: CGColor(gray: 0, alpha: 0.36)
            )
            ctx.addPath(shadowPath)
            ctx.setFillColor(CGColor(gray: 0.08, alpha: 0.9))
            ctx.fillPath()
            ctx.restoreGState()

            // 近距立体环境阴影
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -options.shadowRadius * 0.12 * scaleFactor),
                blur: options.shadowRadius * 0.35 * scaleFactor,
                color: CGColor(gray: 0, alpha: 0.25)
            )
            ctx.addPath(shadowPath)
            ctx.setFillColor(CGColor(gray: 0.08, alpha: 0.9))
            ctx.fillPath()
            ctx.restoreGState()
        }

        // 4. 玻璃描边外框（Shots.so 质感半透明玻璃圈）
        if glassBezel > 0 {
            ctx.saveGState()
            ctx.addPath(shadowPath)
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.16))
            ctx.fillPath()
            ctx.addPath(shadowPath)
            ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.28))
            ctx.setLineWidth(max(1.0 * scaleFactor, 1.0))
            ctx.strokePath()
            ctx.restoreGState()
        }

        // 5. 裁剪圆角并绘制主体内容
        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.clip()

        if options.frameStyle == .macOSChrome {
            let barRect = CGRect(x: cardRect.minX, y: cardRect.maxY - chromeH, width: cardW, height: chromeH)
            ctx.setFillColor(CGColor(srgbRed: 0.15, green: 0.16, blue: 0.19, alpha: 1))
            ctx.fill(barRect)

            let dotR = 5.0 * scaleFactor
            let dotY = barRect.midY
            let startX = barRect.minX + 16 * scaleFactor
            let gap = 18 * scaleFactor
            let dotColors: [CGColor] = [
                CGColor(srgbRed: 1.0, green: 0.37, blue: 0.34, alpha: 1),
                CGColor(srgbRed: 1.0, green: 0.74, blue: 0.18, alpha: 1),
                CGColor(srgbRed: 0.15, green: 0.79, blue: 0.25, alpha: 1)
            ]
            for (i, dc) in dotColors.enumerated() {
                let cx = startX + CGFloat(i) * gap
                ctx.setFillColor(dc)
                ctx.fillEllipse(in: CGRect(x: cx - dotR, y: dotY - dotR, width: dotR * 2, height: dotR * 2))
            }

            let trimmedTitle = options.windowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedTitle.isEmpty {
                drawCenteredCoreText(
                    trimmedTitle,
                    in: barRect,
                    fontSize: 11.5 * scaleFactor,
                    color: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.72),
                    ctx: ctx
                )
            }
        }

        let imageRect = CGRect(x: cardRect.minX, y: cardRect.minY, width: srcW, height: srcH)
        ctx.interpolationQuality = .high
        ctx.draw(source, in: imageRect)
        ctx.restoreGState()

        // 6. 精致 1px 高光细描边
        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.22))
        ctx.setLineWidth(max(1.0 * scaleFactor, 1.0))
        ctx.strokePath()
        ctx.restoreGState()

        // 7. 水印层（支持文字水印 / 图片 Logo 水印，支持全图斜向平铺与五方位角落署名）
        if options.watermark.mode != .none {
            drawWatermark(
                in: ctx,
                canvasRect: canvasRect,
                scaleFactor: scaleFactor,
                watermark: options.watermark,
                watermarkImage: watermarkImage
            )
        }

        return ctx.makeImage()
    }

    // MARK: - Watermark Engine

    private static func drawWatermark(
        in ctx: CGContext,
        canvasRect: CGRect,
        scaleFactor: CGFloat,
        watermark: WatermarkOptions,
        watermarkImage: CGImage?
    ) {
        let alpha = min(max(watermark.opacity, 0.05), 1.0)
        switch watermark.mode {
        case .none:
            return

        case .text:
            let text = watermark.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            let fontSize = max(watermark.fontSize * scaleFactor, 10)
            let font = CTFontCreateWithName("PingFangSC-Semibold" as CFString, fontSize, nil)
            let fg = CGColor(
                srgbRed: CGFloat(watermark.color.r) / 255.0,
                green: CGFloat(watermark.color.g) / 255.0,
                blue: CGFloat(watermark.color.b) / 255.0,
                alpha: alpha
            )
            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): fg
            ]
            let attrStr = NSAttributedString(string: text, attributes: attrs)
            let line = CTLineCreateWithAttributedString(attrStr)
            let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)

            if watermark.layout == .tiled {
                let stepX = max(bounds.width + watermark.tileSpacing * scaleFactor, 80 * scaleFactor)
                let stepY = max(bounds.height + watermark.tileSpacing * 0.78 * scaleFactor, 64 * scaleFactor)
                let rad = watermark.angleDegrees * .pi / 180.0
                let diag = hypot(canvasRect.width, canvasRect.height)

                ctx.saveGState()
                ctx.translateBy(x: canvasRect.midX, y: canvasRect.midY)
                ctx.rotate(by: rad)
                ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 2, color: CGColor(gray: 0, alpha: alpha * 0.35))

                var y = -diag * 0.65
                var rowIdx = 0
                while y <= diag * 0.65 {
                    let xOffset: CGFloat = (rowIdx % 2 == 0) ? 0 : stepX * 0.5
                    var x = -diag * 0.65 + xOffset
                    while x <= diag * 0.65 {
                        ctx.textMatrix = .identity
                        ctx.textPosition = CGPoint(x: x - bounds.midX, y: y - bounds.midY)
                        CTLineDraw(line, ctx)
                        x += stepX
                    }
                    y += stepY
                    rowIdx += 1
                }
                ctx.restoreGState()
            } else {
                let margin = 22.0 * scaleFactor
                let origin = singlePlacementOrigin(
                    itemSize: bounds.size,
                    canvasRect: canvasRect,
                    layout: watermark.layout,
                    margin: margin
                )
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: -1.5), blur: 3.0 * scaleFactor, color: CGColor(gray: 0, alpha: alpha * 0.45))
                ctx.textMatrix = .identity
                ctx.textPosition = CGPoint(x: origin.x - bounds.minX, y: origin.y - bounds.minY)
                CTLineDraw(line, ctx)
                ctx.restoreGState()
            }

        case .image:
            guard let img = watermarkImage, img.width > 0, img.height > 0 else { return }
            let aspect = CGFloat(img.width) / CGFloat(img.height)
            let targetW = max(min(canvasRect.width * watermark.imageScale, canvasRect.width * 0.5), 28 * scaleFactor)
            let targetH = targetW / max(aspect, 0.1)
            let itemSize = CGSize(width: targetW, height: targetH)

            ctx.saveGState()
            ctx.setAlpha(alpha)
            ctx.interpolationQuality = .high

            if watermark.layout == .tiled {
                let stepX = max(targetW + watermark.tileSpacing * scaleFactor, 90 * scaleFactor)
                let stepY = max(targetH + watermark.tileSpacing * 0.85 * scaleFactor, 80 * scaleFactor)
                let rad = watermark.angleDegrees * .pi / 180.0
                let diag = hypot(canvasRect.width, canvasRect.height)

                ctx.translateBy(x: canvasRect.midX, y: canvasRect.midY)
                ctx.rotate(by: rad)
                var y = -diag * 0.65
                var rowIdx = 0
                while y <= diag * 0.65 {
                    let xOffset: CGFloat = (rowIdx % 2 == 0) ? 0 : stepX * 0.5
                    var x = -diag * 0.65 + xOffset
                    while x <= diag * 0.65 {
                        ctx.draw(img, in: CGRect(x: x - targetW * 0.5, y: y - targetH * 0.5, width: targetW, height: targetH))
                        x += stepX
                    }
                    y += stepY
                    rowIdx += 1
                }
            } else {
                let margin = 22.0 * scaleFactor
                let origin = singlePlacementOrigin(
                    itemSize: itemSize,
                    canvasRect: canvasRect,
                    layout: watermark.layout,
                    margin: margin
                )
                ctx.draw(img, in: CGRect(origin: origin, size: itemSize))
            }
            ctx.restoreGState()
        }
    }

    private static func singlePlacementOrigin(
        itemSize: CGSize,
        canvasRect: CGRect,
        layout: WatermarkOptions.Layout,
        margin: CGFloat
    ) -> CGPoint {
        switch layout {
        case .bottomRight:
            return CGPoint(x: canvasRect.maxX - itemSize.width - margin, y: canvasRect.minY + margin)
        case .bottomLeft:
            return CGPoint(x: canvasRect.minX + margin, y: canvasRect.minY + margin)
        case .topRight:
            return CGPoint(x: canvasRect.maxX - itemSize.width - margin, y: canvasRect.maxY - itemSize.height - margin)
        case .topLeft:
            return CGPoint(x: canvasRect.minX + margin, y: canvasRect.maxY - itemSize.height - margin)
        case .center, .tiled:
            return CGPoint(x: canvasRect.midX - itemSize.width * 0.5, y: canvasRect.midY - itemSize.height * 0.5)
        }
    }

    private static func drawCenteredCoreText(
        _ text: String,
        in rect: CGRect,
        fontSize: CGFloat,
        color: CGColor,
        ctx: CGContext
    ) {
        let font = CTFontCreateWithName("PingFangSC-Medium" as CFString, fontSize, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: rect.midX - bounds.midX, y: rect.midY - bounds.midY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}
