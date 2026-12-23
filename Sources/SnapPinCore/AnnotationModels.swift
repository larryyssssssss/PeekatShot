import Foundation
import CoreGraphics
import CoreText
import CoreImage

public enum AnnotationTool: String, CaseIterable, Codable, Sendable {
    case select
    case rectangle
    case ellipse
    case arrow
    case pen
    case highlighter
    case mosaic
    case spotlight
    case text
    case stepNumber
    case ruler

    public var label: String {
        switch self {
        case .select:      return L10n.t("Move Selection", zh: "移动选区")
        case .rectangle:   return L10n.t("Rectangle", zh: "矩形")
        case .ellipse:     return L10n.t("Ellipse", zh: "椭圆")
        case .arrow:       return L10n.t("Arrow", zh: "箭头")
        case .pen:         return L10n.t("Pen", zh: "画笔")
        case .highlighter: return L10n.t("Highlighter", zh: "荧光笔")
        case .mosaic:      return L10n.t("Pixelate or Blur", zh: "马赛克/模糊")
        case .spotlight:   return L10n.t("Spotlight", zh: "聚光灯聚焦")
        case .text:        return L10n.t("Text", zh: "文字")
        case .stepNumber:  return L10n.t("Numbered Step", zh: "序号标")
        case .ruler:       return L10n.t("Pixel Ruler", zh: "像素标尺")
        }
    }
}

public enum MosaicStyle: String, CaseIterable, Codable, Sendable {
    case pixelate
    case blur

    public var label: String {
        switch self {
        case .pixelate: return L10n.t("Pixelate", zh: "像素马赛克")
        case .blur:     return L10n.t("Blur", zh: "高斯模糊")
        }
    }
}

public struct AnnotationItem: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public var tool: AnnotationTool
    public var color: RGBAColor
    public var lineWidth: CGFloat
    public var isFilled: Bool
    public var startPoint: CGPoint
    public var endPoint: CGPoint
    public var points: [CGPoint]
    public var text: String
    public var fontSize: CGFloat
    public var stepNumber: Int
    public var mosaicStyle: MosaicStyle

    public init(
        id: UUID = UUID(),
        tool: AnnotationTool,
        color: RGBAColor,
        lineWidth: CGFloat = 3,
        isFilled: Bool = false,
        startPoint: CGPoint = .zero,
        endPoint: CGPoint = .zero,
        points: [CGPoint] = [],
        text: String = "",
        fontSize: CGFloat = 18,
        stepNumber: Int = 1,
        mosaicStyle: MosaicStyle = .pixelate
    ) {
        self.id = id
        self.tool = tool
        self.color = color
        self.lineWidth = lineWidth
        self.isFilled = isFilled
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.points = points
        self.text = text
        self.fontSize = fontSize
        self.stepNumber = stepNumber
        self.mosaicStyle = mosaicStyle
    }

    public var boundingRect: CGRect {
        switch tool {
        case .pen, .highlighter:
            guard let first = points.first else { return .zero }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in points {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            let pad = max(lineWidth, 8)
            return CGRect(x: minX - pad, y: minY - pad, width: max(maxX - minX + pad * 2, 16), height: max(maxY - minY + pad * 2, 16))
        case .stepNumber:
            let r = max(12 + lineWidth * 1.8, 14)
            let circle = CGRect(x: startPoint.x - r, y: startPoint.y - r, width: r * 2, height: r * 2)
            let tail = CGRect(x: endPoint.x - 4, y: endPoint.y - 4, width: 8, height: 8)
            return circle.union(tail)
        case .text:
            let lines = max(text.components(separatedBy: .newlines).count, 1)
            let maxChars = max(text.components(separatedBy: .newlines).map(\.count).max() ?? 1, 1)
            let estW = max(CGFloat(maxChars) * fontSize * 0.72, 48)
            let estH = CGFloat(lines) * fontSize * 1.38
            return CGRect(x: startPoint.x - 4, y: startPoint.y - 4, width: estW + 12, height: estH + 8)
        default:
            return CoordinateConverter.normalizedRect(from: startPoint, to: endPoint)
        }
    }

    /// 命中检测（用于标注二次点选、拖拽与单删）
    public func hitTest(point: CGPoint, tolerance: CGFloat = 8) -> Bool {
        switch tool {
        case .select:
            return false
        case .arrow, .ruler:
            return Self.distanceFromPoint(point, toSegmentStart: startPoint, end: endPoint) <= max(tolerance, lineWidth + 5)
        case .pen, .highlighter:
            guard points.count >= 2 else {
                return points.first.map { hypot(point.x - $0.x, point.y - $0.y) <= tolerance } ?? false
            }
            let tol = tool == .highlighter ? max(lineWidth * 2.5, 14) : max(tolerance, lineWidth + 4)
            for i in 0..<(points.count - 1) {
                if Self.distanceFromPoint(point, toSegmentStart: points[i], end: points[i + 1]) <= tol {
                    return true
                }
            }
            return false
        case .rectangle, .ellipse:
            let r = boundingRect
            if isFilled {
                return r.insetBy(dx: -tolerance * 0.5, dy: -tolerance * 0.5).contains(point)
            }
            let outer = r.insetBy(dx: -max(tolerance, lineWidth), dy: -max(tolerance, lineWidth))
            let inner = r.insetBy(dx: max(tolerance, lineWidth), dy: max(tolerance, lineWidth))
            return outer.contains(point) && (!inner.isNull && !inner.contains(point) || r.width < tolerance * 3 || r.height < tolerance * 3)
        case .mosaic, .spotlight, .text, .stepNumber:
            return boundingRect.insetBy(dx: -tolerance * 0.5, dy: -tolerance * 0.5).contains(point)
        }
    }

    /// 平移整个标注对象（用于二次拖拽微调位置）
    public mutating func translate(dx: CGFloat, dy: CGFloat) {
        startPoint = CGPoint(x: startPoint.x + dx, y: startPoint.y + dy)
        endPoint = CGPoint(x: endPoint.x + dx, y: endPoint.y + dy)
        if !points.isEmpty {
            points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        }
    }

    private static func distanceFromPoint(_ p: CGPoint, toSegmentStart a: CGPoint, end b: CGPoint) -> CGFloat {
        let abx = b.x - a.x
        let aby = b.y - a.y
        let lenSq = abx * abx + aby * aby
        if lenSq < 0.0001 { return hypot(p.x - a.x, p.y - a.y) }
        let t = min(max(((p.x - a.x) * abx + (p.y - a.y) * aby) / lenSq, 0), 1)
        let projX = a.x + t * abx
        let projY = a.y + t * aby
        return hypot(p.x - projX, p.y - projY)
    }
}

/// 标注撤销/重做与二次编辑管理器（基于不可变快照栈，新增/拖拽/改字/单删全部支持完整 ⌘Z / ⌘⇧Z）
public final class AnnotationDocument {
    public private(set) var items: [AnnotationItem] = []
    private var undoSnapshots: [[AnnotationItem]] = []
    private var redoSnapshots: [[AnnotationItem]] = []

    public init(items: [AnnotationItem] = []) { self.items = items }

    public func addBatch(_ batch: [AnnotationItem]) {
        guard !batch.isEmpty else { return }
        pushSnapshot()
        items.append(contentsOf: batch)
    }

    public var canUndo: Bool { !undoSnapshots.isEmpty }
    public var canRedo: Bool { !redoSnapshots.isEmpty }

    public var nextStepNumber: Int {
        let maxNum = items
            .filter { $0.tool == .stepNumber }
            .map(\.stepNumber)
            .max() ?? 0
        return maxNum + 1
    }

    private func pushSnapshot() {
        undoSnapshots.append(items)
        if undoSnapshots.count > 60 {
            undoSnapshots.removeFirst()
        }
        redoSnapshots.removeAll()
    }

    public func add(_ item: AnnotationItem) {
        pushSnapshot()
        items.append(item)
    }

    /// 添加水平荧光笔标注：若与同一行已有「同色」水平荧光笔重叠或相接，自动合并为单条平滑标记（防叠黑）；异色则正常叠加
    public func addOrMergeSameColorHighlighter(_ item: AnnotationItem) {
        guard item.tool == .highlighter,
              item.points.count == 2,
              let p0 = item.points.first,
              let p1 = item.points.last,
              abs(p0.y - p1.y) <= 3.0
        else {
            add(item)
            return
        }

        var mergedMinX = min(p0.x, p1.x)
        var mergedMaxX = max(p0.x, p1.x)
        var mergedY = (p0.y + p1.y) * 0.5
        var mergedLineWidth = item.lineWidth
        let bandHalfH = max(item.lineWidth * 4.5, 16) * 0.65

        var overlappingIndices: [Int] = []
        for (idx, existing) in items.enumerated() {
            guard existing.tool == .highlighter,
                  existing.color == item.color,
                  existing.points.count == 2,
                  let e0 = existing.points.first,
                  let e1 = existing.points.last,
                  abs(e0.y - e1.y) <= 3.0
            else { continue }

            let eMinX = min(e0.x, e1.x)
            let eMaxX = max(e0.x, e1.x)
            let eY = (e0.y + e1.y) * 0.5
            guard abs(eY - mergedY) <= bandHalfH,
                  min(mergedMaxX, eMaxX) >= max(mergedMinX, eMinX) - 10
            else { continue }

            overlappingIndices.append(idx)
            mergedMinX = min(mergedMinX, eMinX)
            mergedMaxX = max(mergedMaxX, eMaxX)
            mergedY = eY
            mergedLineWidth = max(mergedLineWidth, existing.lineWidth)
        }

        guard !overlappingIndices.isEmpty else {
            add(item)
            return
        }

        pushSnapshot()
        for idx in overlappingIndices.reversed() {
            items.remove(at: idx)
        }
        var merged = item
        let startPt = CGPoint(x: mergedMinX, y: mergedY)
        let endPt = CGPoint(x: mergedMaxX, y: mergedY)
        merged.startPoint = startPt
        merged.endPoint = endPt
        merged.points = [startPt, endPt]
        merged.lineWidth = mergedLineWidth
        items.append(merged)
    }

    public func updateItem(id: UUID, mutate: (inout AnnotationItem) -> Void) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        mutate(&items[idx])
    }

    public func hitTestTopmost(at point: CGPoint) -> UUID? {
        for item in items.reversed() {
            if item.hitTest(point: point) {
                return item.id
            }
        }
        return nil
    }

    public func item(withID id: UUID) -> AnnotationItem? {
        items.first { $0.id == id }
    }

    public func beginMutatingItem() {
        pushSnapshot()
    }

    public func translateItem(id: UUID, dx: CGFloat, dy: CGFloat) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].translate(dx: dx, dy: dy)
    }

    public func updateText(id: UUID, text: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        pushSnapshot()
        items[idx].text = text
    }

    @discardableResult
    public func remove(id: UUID) -> Bool {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return false }
        pushSnapshot()
        items.remove(at: idx)
        return true
    }

    @discardableResult
    public func undo() -> Bool {
        guard let prev = undoSnapshots.popLast() else { return false }
        redoSnapshots.append(items)
        items = prev
        return true
    }

    @discardableResult
    public func redo() -> Bool {
        guard let next = redoSnapshots.popLast() else { return false }
        undoSnapshots.append(items)
        items = next
        return true
    }

    public func clear() {
        items.removeAll()
        undoSnapshots.removeAll()
        redoSnapshots.removeAll()
    }
}

/// 高清矢量标注 + CoreImage 马赛克/高斯模糊统一渲染器
/// 所有绘制均采用 Flipped 坐标（左上角原点，Y 轴向下），预览画布与最终导出像素级一致
public enum AnnotationRenderer {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    public static func render(
        items: [AnnotationItem],
        in ctx: CGContext,
        sourceImage: CGImage?,
        imageScale: CGFloat,
        originOffset: CGPoint = .zero,
        canvasBounds: CGRect? = nil
    ) {
        ctx.saveGState()
        ctx.translateBy(x: -originOffset.x, y: -originOffset.y)

        // 先绘制底层马赛克与聚光灯（聚光灯压暗周围、保留高亮框，再叠加上层矢量标注）
        let spotlights = items.filter { $0.tool == .spotlight && ($0.boundingRect.width >= 2 && $0.boundingRect.height >= 2) }
        if !spotlights.isEmpty {
            let dimBounds = canvasBounds ?? CGRect(x: -10000, y: -10000, width: 20000, height: 20000)
            ctx.saveGState()
            let maskPath = CGMutablePath()
            maskPath.addRect(dimBounds)
            for sp in spotlights {
                let r = sp.boundingRect
                let corner = min(8, min(r.width, r.height) * 0.2)
                maskPath.addRoundedRect(in: r, cornerWidth: corner, cornerHeight: corner)
            }
            ctx.addPath(maskPath)
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.56))
            ctx.fillPath(using: .evenOdd)

            // 为每个聚光灯镂空区域绘制细白发光描边
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.85))
            ctx.setLineWidth(1.5)
            for sp in spotlights {
                let r = sp.boundingRect
                let corner = min(8, min(r.width, r.height) * 0.2)
                let borderPath = CGPath(roundedRect: r, cornerWidth: corner, cornerHeight: corner, transform: nil)
                ctx.addPath(borderPath)
                ctx.strokePath()
            }
            ctx.restoreGState()
        }

        for item in items where item.tool != .spotlight {
            drawItem(item, in: ctx, sourceImage: sourceImage, imageScale: imageScale)
        }
        ctx.restoreGState()
    }

    public static func drawItem(
        _ item: AnnotationItem,
        in ctx: CGContext,
        sourceImage: CGImage?,
        imageScale: CGFloat
    ) {
        ctx.saveGState()
        defer { ctx.restoreGState() }

        switch item.tool {
        case .select:
            break

        case .rectangle:
            let rect = item.boundingRect
            guard rect.width >= 1 || rect.height >= 1 else { return }
            if item.isFilled {
                ctx.setFillColor(item.color.cgColor)
                ctx.fill(rect)
            } else {
                ctx.setStrokeColor(item.color.cgColor)
                ctx.setLineWidth(item.lineWidth)
                ctx.setLineJoin(.round)
                ctx.stroke(rect)
            }

        case .ellipse:
            let rect = item.boundingRect
            guard rect.width >= 1 || rect.height >= 1 else { return }
            if item.isFilled {
                ctx.setFillColor(item.color.cgColor)
                ctx.fillEllipse(in: rect)
            } else {
                ctx.setStrokeColor(item.color.cgColor)
                ctx.setLineWidth(item.lineWidth)
                ctx.strokeEllipse(in: rect)
            }

        case .arrow:
            drawTaperedArrow(from: item.startPoint, to: item.endPoint, lineWidth: item.lineWidth, color: item.color.cgColor, in: ctx)

        case .pen:
            drawSmoothPath(points: item.points, lineWidth: item.lineWidth, color: item.color.cgColor, alpha: 1.0, in: ctx)

        case .highlighter:
            let width = max(item.lineWidth * 4.5, 16)
            ctx.setBlendMode(.multiply)
            drawSmoothPath(points: item.points, lineWidth: width, color: item.color.cgColor, alpha: 0.38, in: ctx)

        case .mosaic:
            drawMosaic(item: item, sourceImage: sourceImage, imageScale: imageScale, in: ctx)

        case .spotlight:
            break

        case .text:
            drawTextAnnotation(item: item, in: ctx)

        case .stepNumber:
            drawStepBadge(item: item, in: ctx)

        case .ruler:
            drawRulerMeasurement(item: item, imageScale: imageScale, in: ctx)
        }
    }

    /// 导出最终裁剪并合成标注后的高清 CGImage
    public static func exportCompositeImage(
        sourceImage: CGImage,
        cropLocalRect: CGRect,
        scaleFactor: CGFloat,
        items: [AnnotationItem]
    ) -> CGImage? {
        let pixelRect = CoordinateConverter.viewLocalToImagePixelRect(
            localRect: cropLocalRect,
            scaleFactor: scaleFactor,
            imagePixelWidth: sourceImage.width,
            imagePixelHeight: sourceImage.height
        )
        guard pixelRect.width >= 1, pixelRect.height >= 1,
              let cropped = sourceImage.cropping(to: pixelRect)
        else { return nil }

        let outW = cropped.width
        let outH = cropped.height
        let colorSpace = sourceImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        // 先绘制原图（标准左下角原点）
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: outW, height: outH))

        // 切换到 Flipped 逻辑点坐标系绘制所有矢量标注
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(outH))
        ctx.scaleBy(x: scaleFactor, y: -scaleFactor)
        render(
            items: items,
            in: ctx,
            sourceImage: sourceImage,
            imageScale: scaleFactor,
            originOffset: CGPoint(
                x: pixelRect.origin.x / scaleFactor,
                y: pixelRect.origin.y / scaleFactor
            )
        )
        ctx.restoreGState()

        return ctx.makeImage()
    }

    // MARK: - Private Drawing Helpers

    private static func drawTaperedArrow(
        from start: CGPoint,
        to end: CGPoint,
        lineWidth: CGFloat,
        color: CGColor,
        in ctx: CGContext
    ) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 3 else { return }

        let angle = atan2(dy, dx)
        let headLen = min(max(lineWidth * 4.5, 14), length * 0.48)
        let headWidth = headLen * 0.72
        let tailWidth = max(lineWidth * 0.45, 1.5)
        let neckWidth = max(lineWidth * 1.35, 3.5)

        let ux = cos(angle)
        let uy = sin(angle)
        let px = -uy
        let py = ux

        let neck = CGPoint(x: end.x - ux * headLen * 0.78, y: end.y - uy * headLen * 0.78)
        let wingBase = CGPoint(x: end.x - ux * headLen, y: end.y - uy * headLen)

        let path = CGMutablePath()
        path.move(to: CGPoint(x: start.x + px * tailWidth * 0.5, y: start.y + py * tailWidth * 0.5))
        path.addLine(to: CGPoint(x: neck.x + px * neckWidth * 0.5, y: neck.y + py * neckWidth * 0.5))
        path.addLine(to: CGPoint(x: wingBase.x + px * headWidth * 0.5, y: wingBase.y + py * headWidth * 0.5))
        path.addLine(to: end)
        path.addLine(to: CGPoint(x: wingBase.x - px * headWidth * 0.5, y: wingBase.y - py * headWidth * 0.5))
        path.addLine(to: CGPoint(x: neck.x - px * neckWidth * 0.5, y: neck.y - py * neckWidth * 0.5))
        path.addLine(to: CGPoint(x: start.x - px * tailWidth * 0.5, y: start.y - py * tailWidth * 0.5))
        path.closeSubpath()

        ctx.setFillColor(color)
        ctx.addPath(path)
        ctx.fillPath()
    }

    private static func drawSmoothPath(
        points: [CGPoint],
        lineWidth: CGFloat,
        color: CGColor,
        alpha: CGFloat,
        in ctx: CGContext
    ) {
        guard !points.isEmpty else { return }
        ctx.setAlpha(alpha)
        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        if points.count == 1 {
            let p = points[0]
            ctx.fillEllipse(in: CGRect(x: p.x - lineWidth / 2, y: p.y - lineWidth / 2, width: lineWidth, height: lineWidth))
            return
        }

        let path = CGMutablePath()
        path.move(to: points[0])
        if points.count == 2 {
            path.addLine(to: points[1])
        } else {
            for i in 1..<(points.count - 1) {
                let mid = CGPoint(
                    x: (points[i].x + points[i + 1].x) * 0.5,
                    y: (points[i].y + points[i + 1].y) * 0.5
                )
                path.addQuadCurve(to: mid, control: points[i])
            }
            if let last = points.last {
                path.addLine(to: last)
            }
        }
        ctx.addPath(path)
        ctx.strokePath()
    }

    private static func drawMosaic(
        item: AnnotationItem,
        sourceImage: CGImage?,
        imageScale: CGFloat,
        in ctx: CGContext
    ) {
        let rect = item.boundingRect
        guard rect.width >= 2, rect.height >= 2 else { return }

        guard let sourceImage else {
            // 无底图时的兜底灰格显示
            ctx.setFillColor(CGColor(gray: 0.45, alpha: 0.85))
            ctx.fill(rect)
            return
        }

        let pixelRect = CoordinateConverter.viewLocalToImagePixelRect(
            localRect: rect,
            scaleFactor: imageScale,
            imagePixelWidth: sourceImage.width,
            imagePixelHeight: sourceImage.height
        )
        guard pixelRect.width >= 1, pixelRect.height >= 1,
              let patch = sourceImage.cropping(to: pixelRect)
        else { return }

        // 仅采样选区最外圈背景色（绝不读取内部文字像素）。请复核打码范围。
        let bgLuma = sampleEdgeBackgroundLuminance(of: patch)
        let isDarkBg = bgLuma < 0.52

        let cornerR = min(3.5, min(rect.width, rect.height) * 0.22)
        let clipPath = CGPath(roundedRect: rect, cornerWidth: cornerR, cornerHeight: cornerR, transform: nil)

        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.clip()

        switch item.mosaicStyle {
        case .pixelate:
            // 「自适应商务微格马赛克」：严格按行高切出 3 排精致方格，用确定性伪随机明暗分布彻底覆盖原像素
            let baseGray: CGFloat = isDarkBg ? 0.19 : 0.84
            ctx.setFillColor(CGColor(gray: baseGray, alpha: 1.0))
            ctx.fill(rect)

            let cell = min(max(rect.height / 3.0, 4.5), 9.0)
            var seed: UInt64 = item.id.uuid.0 == 0 ? 0x9E3779B97F4A7C15 : 0x517CC1B727220A95
            withUnsafeBytes(of: item.id.uuid) { raw in
                for b in raw { seed = seed &* 6364136223846793005 &+ UInt64(b) &+ 1442695040888963407 }
            }

            var y = rect.minY
            while y < rect.maxY {
                let h = min(cell, rect.maxY - y)
                var x = rect.minX
                while x < rect.maxX {
                    let w = min(cell, rect.maxX - x)
                    // Xorshift64 伪随机（仅依赖 UUID，与原文字像素完全无关！）
                    seed ^= seed << 13
                    seed ^= seed >> 7
                    seed ^= seed << 17
                    let norm = CGFloat(seed & 0xFF) / 255.0
                    let tone: CGFloat
                    if isDarkBg {
                        // 深色背景：高级炭灰~石板灰微渐变（0.15 ~ 0.34）
                        tone = 0.15 + norm * 0.19
                    } else {
                        // 浅色背景：高级云灰~银灰微渐变（0.74 ~ 0.90）
                        tone = 0.74 + norm * 0.16
                    }
                    ctx.setFillColor(CGColor(gray: tone, alpha: 1.0))
                    ctx.fill(CGRect(x: x, y: y, width: w + 0.3, height: h + 0.3))
                    x += cell
                }
                y += cell
            }

        case .blur:
            // 「高级磨砂胶囊遮罩」：彻底抹除原像素，用自适应低饱和斜向柔光渐变呈现 Apple 隐私磨砂质感
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let c1 = isDarkBg
                ? CGColor(srgbRed: 0.18, green: 0.20, blue: 0.24, alpha: 1.0)
                : CGColor(srgbRed: 0.84, green: 0.86, blue: 0.90, alpha: 1.0)
            let c2 = isDarkBg
                ? CGColor(srgbRed: 0.25, green: 0.28, blue: 0.33, alpha: 1.0)
                : CGColor(srgbRed: 0.77, green: 0.80, blue: 0.85, alpha: 1.0)
            if let grad = CGGradient(colorsSpace: colorSpace, colors: [c1, c2] as CFArray, locations: [0, 1]) {
                ctx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: rect.minX, y: rect.minY),
                    end: CGPoint(x: rect.maxX, y: rect.maxY),
                    options: []
                )
            } else {
                ctx.setFillColor(c1)
                ctx.fill(rect)
            }
        }
        ctx.restoreGState()

        // 精致细描边（边界清晰利落，绝不外溢干扰上下行）
        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.setStrokeColor(CGColor(gray: isDarkBg ? 0.50 : 0.62, alpha: 0.38))
        ctx.setLineWidth(0.75)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// 仅采样外边缘 4 个角点像素估算背景明暗（完全不触碰内部文字像素）
    private static func sampleEdgeBackgroundLuminance(of image: CGImage) -> CGFloat {
        guard let buf = PixelBuffer(cgImage: image), buf.width >= 1, buf.height >= 1 else {
            return 0.2
        }
        let pts = [
            (0, 0),
            (buf.width - 1, 0),
            (0, buf.height - 1),
            (buf.width - 1, buf.height - 1)
        ]
        var sum: CGFloat = 0
        for (px, py) in pts {
            let c = buf.colorAt(x: px, y: py)
            sum += (0.299 * CGFloat(c.r) + 0.587 * CGFloat(c.g) + 0.114 * CGFloat(c.b)) / 255.0
        }
        return sum / CGFloat(pts.count)
    }

    private static func drawTextAnnotation(item: AnnotationItem, in ctx: CGContext) {
        let text = item.text
        guard !text.isEmpty else { return }

        let font = CTFontCreateWithName("PingFangSC-Medium" as CFString, item.fontSize, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: item.color.cgColor
        ]

        let lines = text.components(separatedBy: .newlines)
        let lineHeight = item.fontSize * 1.32

        ctx.saveGState()
        // 轻微阴影保证浅色/深色背景都清晰可读
        ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 2.5, color: CGColor(gray: 0, alpha: 0.55))

        for (index, lineText) in lines.enumerated() {
            let attrStr = CFAttributedStringCreate(nil, lineText as CFString, attrs as CFDictionary)!
            let ctLine = CTLineCreateWithAttributedString(attrStr)
            let baselineY = item.startPoint.y + item.fontSize + CGFloat(index) * lineHeight

            ctx.saveGState()
            ctx.textMatrix = .identity
            // 在 Flipped 坐标系中翻转文字矩阵以正立渲染
            ctx.translateBy(x: item.startPoint.x, y: baselineY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.textPosition = .zero
            CTLineDraw(ctLine, ctx)
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    private static func drawStepBadge(item: AnnotationItem, in ctx: CGContext) {
        let radius = max(12 + item.lineWidth * 1.8, 14)
        let center = item.startPoint
        let circleRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)

        // 如果有拖动尾巴，先画气泡尖角
        let tailDist = hypot(item.endPoint.x - center.x, item.endPoint.y - center.y)
        if tailDist > radius * 1.15 {
            let angle = atan2(item.endPoint.y - center.y, item.endPoint.x - center.x)
            let spread: CGFloat = 0.42
            let p1 = CGPoint(x: center.x + cos(angle + spread) * radius * 0.85, y: center.y + sin(angle + spread) * radius * 0.85)
            let p2 = CGPoint(x: center.x + cos(angle - spread) * radius * 0.85, y: center.y + sin(angle - spread) * radius * 0.85)
            let tail = CGMutablePath()
            tail.move(to: p1)
            tail.addLine(to: item.endPoint)
            tail.addLine(to: p2)
            tail.closeSubpath()
            ctx.setFillColor(item.color.cgColor)
            ctx.addPath(tail)
            ctx.fillPath()
        }

        // 外阴影与圆形主体
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 4, color: CGColor(gray: 0, alpha: 0.35))
        ctx.setFillColor(item.color.cgColor)
        ctx.fillEllipse(in: circleRect)
        ctx.restoreGState()

        // 细白描边增强对比度
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.92))
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: circleRect)

        // 居中数字
        let label = "\(item.stepNumber)"
        let fontSize = radius * (label.count > 1 ? 0.95 : 1.12)
        let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, fontSize, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: CGColor(gray: 1, alpha: 1)
        ]
        let attrStr = CFAttributedStringCreate(nil, label as CFString, attrs as CFDictionary)!
        let ctLine = CTLineCreateWithAttributedString(attrStr)
        let bounds = CTLineGetBoundsWithOptions(ctLine, .useGlyphPathBounds)

        ctx.saveGState()
        ctx.translateBy(x: center.x - bounds.width / 2 - bounds.origin.x, y: center.y + bounds.height / 2 + bounds.origin.y)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textMatrix = .identity
        ctx.textPosition = .zero
        CTLineDraw(ctLine, ctx)
        ctx.restoreGState()
    }

    private static func drawRulerMeasurement(item: AnnotationItem, imageScale: CGFloat, in ctx: CGContext) {
        let start = item.startPoint
        let end = item.endPoint
        let dx = end.x - start.x
        let dy = end.y - start.y
        let distPt = hypot(dx, dy)
        guard distPt >= 2 else { return }

        let angle = atan2(dy, dx)
        let px = -sin(angle)
        let py = cos(angle)
        let capHalf: CGFloat = 6.5

        ctx.saveGState()
        ctx.setStrokeColor(item.color.cgColor)
        ctx.setLineWidth(max(item.lineWidth * 0.65, 1.8))
        ctx.setLineCap(.round)

        // 主测距线
        ctx.move(to: start)
        ctx.addLine(to: end)
        // 两端垂直端帽
        ctx.move(to: CGPoint(x: start.x + px * capHalf, y: start.y + py * capHalf))
        ctx.addLine(to: CGPoint(x: start.x - px * capHalf, y: start.y - py * capHalf))
        ctx.move(to: CGPoint(x: end.x + px * capHalf, y: end.y + py * capHalf))
        ctx.addLine(to: CGPoint(x: end.x - px * capHalf, y: end.y - py * capHalf))
        ctx.strokePath()

        // 计算精确像素读数（水平/垂直直接显示 px，斜线同时显示斜距与 Δx×Δy）
        let pixelDist = Int((distPt * imageScale).rounded())
        let pixelDx = Int((abs(dx) * imageScale).rounded())
        let pixelDy = Int((abs(dy) * imageScale).rounded())
        let label: String
        if pixelDx <= 1 {
            label = "\(pixelDy) px"
        } else if pixelDy <= 1 {
            label = "\(pixelDx) px"
        } else {
            label = "\(pixelDist) px (\(pixelDx)×\(pixelDy))"
        }

        let font = CTFontCreateWithName("Menlo-Bold" as CFString, 11.5, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: CGColor(gray: 1, alpha: 1)
        ]
        let attrStr = CFAttributedStringCreate(nil, label as CFString, attrs as CFDictionary)!
        let ctLine = CTLineCreateWithAttributedString(attrStr)
        let textBounds = CTLineGetBoundsWithOptions(ctLine, .useGlyphPathBounds)

        let padX: CGFloat = 7
        let padY: CGFloat = 4
        let pillW = textBounds.width + padX * 2
        let pillH = textBounds.height + padY * 2 + 2
        let mid = CGPoint(x: (start.x + end.x) * 0.5, y: (start.y + end.y) * 0.5)
        let pillRect = CGRect(x: mid.x - pillW * 0.5, y: mid.y - pillH * 0.5, width: pillW, height: pillH)
        let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 5, cornerHeight: 5, transform: nil)

        ctx.setFillColor(item.color.cgColor)
        ctx.addPath(pillPath)
        ctx.fillPath()

        ctx.translateBy(
            x: mid.x - textBounds.width * 0.5 - textBounds.origin.x,
            y: mid.y + textBounds.height * 0.5 + textBounds.origin.y
        )
        ctx.scaleBy(x: 1, y: -1)
        ctx.textMatrix = .identity
        ctx.textPosition = .zero
        CTLineDraw(ctLine, ctx)
        ctx.restoreGState()
    }
}
