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
    case eraser

    public var label: String {
        switch self {
        case .select:      return L10n.t("Move Selection", zh: "移动选区")
        case .rectangle:   return L10n.t("Rectangle", zh: "矩形")
        case .ellipse:     return L10n.t("Ellipse", zh: "椭圆")
        case .arrow:       return L10n.t("Arrow", zh: "箭头")
        case .pen:         return L10n.t("Pen", zh: "画笔")
        case .highlighter: return L10n.t("Highlighter", zh: "荧光笔")
        case .mosaic:      return L10n.t("Mosaic", zh: "马赛克")
        case .spotlight:   return L10n.t("Spotlight", zh: "聚光灯聚焦")
        case .text:        return L10n.t("Text", zh: "文字")
        case .stepNumber:  return L10n.t("Numbered Step", zh: "序号标")
        case .ruler:       return L10n.t("Pixel Ruler", zh: "像素标尺")
        case .eraser:      return L10n.t("Eraser", zh: "橡皮擦")
        }
    }
}

public enum MosaicStyle: String, CaseIterable, Codable, Sendable {
    case pixelate
    case blur
    case cat
    case paw
    case blossom
    case star
    case bunny
    case bear
    case heart
    case bow
    case strawberry
    case cherries
    case cloud
    case moon
    case sparkles
    case leaf

    public var label: String {
        switch self {
        case .pixelate: return L10n.t("Pixelate", zh: "像素马赛克")
        case .blur:     return L10n.t("Frosted", zh: "磨砂")
        case .cat:      return L10n.t("Cat", zh: "猫猫")
        case .paw:      return L10n.t("Paw prints", zh: "爪印")
        case .blossom:  return L10n.t("Cherry blossom", zh: "樱花")
        case .star:     return L10n.t("Star", zh: "星星")
        case .bunny:    return L10n.t("Bunny", zh: "兔兔")
        case .bear:     return L10n.t("Bear", zh: "小熊")
        case .heart:    return L10n.t("Pink heart", zh: "粉心")
        case .bow:      return L10n.t("Bow", zh: "蝴蝶结")
        case .strawberry: return L10n.t("Strawberry", zh: "草莓")
        case .cherries: return L10n.t("Cherries", zh: "樱桃")
        case .cloud:    return L10n.t("Cloud", zh: "云朵")
        case .moon:     return L10n.t("Crescent moon", zh: "月牙")
        case .sparkles: return L10n.t("Sparkles", zh: "闪光")
        case .leaf:     return L10n.t("Leaves", zh: "绿叶")
        }
    }
}

public enum MarkerHandle: CaseIterable, Sendable {
    case left, right, top, bottom

    public func position(in band: CGRect) -> CGPoint {
        switch self {
        case .left: return CGPoint(x: band.minX, y: band.midY)
        case .right: return CGPoint(x: band.maxX, y: band.midY)
        case .top: return CGPoint(x: band.midX, y: band.minY)
        case .bottom: return CGPoint(x: band.midX, y: band.maxY)
        }
    }

    public static func hit(at point: CGPoint, band: CGRect, scale: CGFloat = 1) -> Self? {
        let radius = 5 * scale
        let inset = min(scale, band.height / 8, band.width / 8)
        return allCases.compactMap { handle -> (Self, CGFloat)? in
            switch handle {
            case .left where point.x > band.minX + inset: return nil
            case .right where point.x < band.maxX - inset: return nil
            case .top where point.y > band.minY + inset: return nil
            case .bottom where point.y < band.maxY - inset: return nil
            default: break
            }
            let center = handle.position(in: band)
            let distance = hypot(center.x - point.x, center.y - point.y)
            return distance <= radius ? (handle, distance) : nil
        }.min(by: { $0.1 < $1.1 })?.0
    }

    public func resize(_ band: CGRect, by delta: CGPoint, inside bounds: CGRect) -> CGRect {
        var rect = band
        switch self {
        case .left:
            rect.origin.x = min(max(band.minX + delta.x, bounds.minX), band.maxX - 3)
            rect.size.width = band.maxX - rect.minX
        case .right:
            rect.size.width = max(3, min(band.maxX + delta.x, bounds.maxX) - band.minX)
        case .top:
            rect.origin.y = min(max(band.minY + delta.y, bounds.minY), band.maxY - 4)
            rect.size.height = band.maxY - rect.minY
        case .bottom:
            rect.size.height = max(4, min(band.maxY + delta.y, bounds.maxY) - band.minY)
        }
        return rect
    }

    public static func draw(in context: CGContext, band: CGRect, scale: CGFloat = 1) {
        context.saveGState()
        context.setLineDash(phase: 0, lengths: [])
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        for handle in allCases {
            let point = handle.position(in: band)
            let size = 7 * scale
            let dot = CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size)
            context.fillEllipse(in: dot)
            context.strokeEllipse(in: dot)
        }
        context.restoreGState()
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
    public var textBackgroundColor: RGBAColor?
    public var stepNumber: Int
    public var mosaicStyle: MosaicStyle
    public var mosaicPatternSize: CGFloat?
    // Absent in older projects, which use the original brush-width rule.
    public var highlighterHeight: CGFloat?
    var isTextHighlight: Bool?
    public var stepRadius: CGFloat?
    public var stepBorderHidden: Bool?
    public var stepBorderColor: RGBAColor?
    public var spotlightOutlineWidth: CGFloat?
    public var erasures: [AnnotationErasure]?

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
        textBackgroundColor: RGBAColor? = nil,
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
        self.textBackgroundColor = textBackgroundColor
        self.stepNumber = stepNumber
        self.mosaicStyle = mosaicStyle
    }

    public var boundingRect: CGRect {
        switch tool {
        case .pen, .highlighter:
            if let band = textHighlightBand { return band }
            guard let first = points.first else { return .zero }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in points {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            let pad = tool == .highlighter ? markerHeight / 2 : max(lineWidth, 8)
            return CGRect(x: minX - pad, y: minY - pad, width: max(maxX - minX + pad * 2, 16), height: max(maxY - minY + pad * 2, 16))
        case .stepNumber:
            let r = badgeRadius
            let circle = CGRect(x: startPoint.x - r, y: startPoint.y - r, width: r * 2, height: r * 2)
            let tail = CGRect(x: endPoint.x - 4, y: endPoint.y - 4, width: 8, height: 8)
            return circle.union(tail)
        case .text:
            return AnnotationTextLayout(item: self).bounds
        case .arrow:
            return AnnotationRenderer.arrowPath(from: startPoint, to: endPoint, lineWidth: lineWidth)?.boundingBoxOfPath
                ?? CoordinateConverter.normalizedRect(from: startPoint, to: endPoint)
        case .ruler:
            return CoordinateConverter.normalizedRect(from: startPoint, to: endPoint).insetBy(dx: -7, dy: -7)
        default:
            return CoordinateConverter.normalizedRect(from: startPoint, to: endPoint)
        }
    }

    /// 命中检测（用于标注二次点选、拖拽与单删）
    public func hitTest(point: CGPoint, tolerance: CGFloat = 8) -> Bool {
        guard erasures?.contains(where: { $0.path.contains(point) }) != true else { return false }
        switch tool {
        case .select, .eraser:
            return false
        case .arrow:
            let path = AnnotationRenderer.arrowPath(from: startPoint, to: endPoint, lineWidth: lineWidth)
            return path?.contains(point) == true ||
                Self.distanceFromPoint(point, toSegmentStart: startPoint, end: endPoint) <= tolerance
        case .ruler:
            return Self.distanceFromPoint(point, toSegmentStart: startPoint, end: endPoint) <= max(tolerance, lineWidth + 5)
        case .pen, .highlighter:
            if let band = textHighlightBand { return band.insetBy(dx: -2, dy: -2).contains(point) }
            guard points.count >= 2 else {
                return points.first.map { hypot(point.x - $0.x, point.y - $0.y) <= tolerance } ?? false
            }
            let tol = tool == .highlighter ? max(markerHeight / 2 + 2, 5) : max(tolerance, lineWidth + 4)
            for i in 0..<(points.count - 1) {
                if Self.distanceFromPoint(point, toSegmentStart: points[i], end: points[i + 1]) <= tol {
                    return true
                }
            }
            return false
        case .ellipse:
            let r = boundingRect
            guard r.width > 0, r.height > 0 else { return false }
            let edge = max(tolerance, lineWidth / 2)
            let path = CGPath(ellipseIn: r, transform: nil)
            return (isFilled && path.contains(point)) ||
                path.copy(strokingWithWidth: edge * 2, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(point)
        case .rectangle:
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

    public var markerHeight: CGFloat { highlighterHeight ?? max(lineWidth * 4.5, 16) }

    public var horizontalMarker: CGRect? {
        guard tool == .highlighter, points.count == 2, abs(points[0].y - points[1].y) < 0.5 else { return nil }
        return CGRect(
            x: min(points[0].x, points[1].x),
            y: points[0].y - markerHeight / 2,
            width: abs(points[0].x - points[1].x),
            height: markerHeight
        )
    }

    var textHighlightBand: CGRect? {
        isTextHighlight == true ? horizontalMarker : nil
    }

    public mutating func setHorizontalMarker(_ rect: CGRect) {
        if erasures != nil, let old = horizontalMarker, old.width > 0, old.height > 0 {
            let xScale = rect.width / old.width
            let yScale = rect.height / old.height
            transformErasures(scaleX: xScale, scaleY: yScale) {
                CGPoint(x: rect.minX + ($0.x - old.minX) * xScale, y: rect.minY + ($0.y - old.minY) * yScale)
            }
        }
        startPoint = CGPoint(x: rect.minX, y: rect.midY)
        endPoint = CGPoint(x: rect.maxX, y: rect.midY)
        points = [startPoint, endPoint]
        highlighterHeight = rect.height
    }

    /// 平移整个标注对象（用于二次拖拽微调位置）
    public mutating func translate(dx: CGFloat, dy: CGFloat) {
        startPoint = CGPoint(x: startPoint.x + dx, y: startPoint.y + dy)
        endPoint = CGPoint(x: endPoint.x + dx, y: endPoint.y + dy)
        points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        transformErasures(scaleX: 1, scaleY: 1) { CGPoint(x: $0.x + dx, y: $0.y + dy) }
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

private struct AnnotationTextLayout {
    let lines: [CTLine]
    let bounds: CGRect
    private let firstBaseline: CGFloat
    private let lineHeight: CGFloat

    init(item: AnnotationItem) {
        let font = CTFontCreateWithName("PingFangSC-Medium" as CFString, item.fontSize, nil)
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: item.color.cgColor
        ]
        lines = item.text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: .newlines).map { text in
                let attributed = CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary)!
                return CTLineCreateWithAttributedString(attributed)
            }
        lineHeight = item.fontSize * 1.32
        firstBaseline = item.startPoint.y + item.fontSize
        var area = CGRect(x: item.startPoint.x, y: item.startPoint.y, width: 0, height: item.fontSize)
        for (index, line) in lines.enumerated() {
            let metrics = CTLineGetBoundsWithOptions(line, [])
            let baseline = firstBaseline + CGFloat(index) * lineHeight
            let lineBounds = CGRect(x: item.startPoint.x + metrics.minX, y: baseline - metrics.maxY,
                                    width: max(metrics.width, 1), height: metrics.height)
            area = area.union(lineBounds)
        }
        let padding = item.fontSize * 0.2
        bounds = area.insetBy(dx: -padding, dy: -padding)
    }

    func inkBounds(startX: CGFloat) -> [CGRect] {
        lines.enumerated().compactMap { index, line in
            let metrics = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            guard !metrics.isEmpty else { return nil }
            return CGRect(x: startX + metrics.minX, y: baseline(for: index) - metrics.maxY,
                          width: metrics.width, height: metrics.height)
        }
    }

    func baseline(for index: Int) -> CGFloat {
        firstBaseline + CGFloat(index) * lineHeight
    }
}

/// 标注撤销/重做与二次编辑管理器（基于不可变快照栈，新增/拖拽/改字/单删全部支持完整 ⌘Z / ⌘⇧Z）
public final class AnnotationDocument {
    public private(set) var items: [AnnotationItem] = []
    private var undoSnapshots: [[AnnotationItem]] = []
    private var redoSnapshots: [[AnnotationItem]] = []
    private var pendingPenStrokes: [AnnotationItem] = []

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

    func replaceItems(with replacement: [AnnotationItem]) {
        guard replacement != items else { return }
        pushSnapshot()
        items = replacement
    }

    public func add(_ item: AnnotationItem) {
        pushSnapshot()
        items.append(item)
    }

    public func addPenStroke(_ item: AnnotationItem, textRows: [CGRect]?) {
        let placedText = items.lazy.filter { $0.tool == .text && !$0.text.isEmpty }
            .flatMap { AnnotationTextLayout(item: $0).inkBounds(startX: $0.startPoint.x) }
        let outcome = StrokeSmartSnapper.snapIfAppropriate(item, textLineRects: (textRows ?? []) + placedText)
        add(outcome.item)
        if textRows == nil && !outcome.didSnapToTextLine {
            pendingPenStrokes.append(item)
        }
    }

    public func resolvePendingPenStrokes(textRows: [CGRect]) {
        guard !pendingPenStrokes.isEmpty else { return }
        let corrections = Dictionary(pendingPenStrokes.compactMap { raw in
            let outcome = StrokeSmartSnapper.snapIfAppropriate(raw, textLineRects: textRows)
            return outcome.didSnapToTextLine ? (raw.id, (raw, outcome.item)) : nil
        }, uniquingKeysWith: { _, latest in latest })
        pendingPenStrokes.removeAll()
        guard !corrections.isEmpty else { return }

        // Reconcile the original stroke in each undo state without adding an undo step or overwriting user edits.
        func corrected(_ item: AnnotationItem) -> AnnotationItem {
            guard let (original, aligned) = corrections[item.id], item == original else { return item }
            return aligned
        }
        items = items.map(corrected)
        undoSnapshots = undoSnapshots.map { $0.map(corrected) }
        redoSnapshots = redoSnapshots.map { $0.map(corrected) }
    }

    /// 添加水平荧光笔标注：若与同一行已有「同色」水平荧光笔重叠或相接，自动合并为单条平滑标记（防叠黑）；异色则正常叠加
    public func addOrMergeSameColorHighlighter(_ item: AnnotationItem) {
        addOrMergeSameColorHighlighters([item])
    }

    public func addOrMergeSameColorHighlighters(_ batch: [AnnotationItem]) {
        guard !batch.isEmpty else { return }
        pushSnapshot()
        for item in batch {
            mergeOrAppendHighlighter(item)
        }
    }

    private func mergeOrAppendHighlighter(_ item: AnnotationItem) {
        guard var band = item.horizontalMarker else {
            items.append(item)
            return
        }

        var overlappingIndices: [Int] = []
        for (idx, existing) in items.enumerated() {
            guard existing.erasures == nil, item.erasures == nil, existing.color == item.color,
                  (existing.isTextHighlight == true) == (item.isTextHighlight == true),
                  let other = existing.horizontalMarker,
                  abs(other.midY - band.midY) <= min(5, min(band.height, other.height) * 0.35),
                  min(band.maxX, other.maxX) >= max(band.minX, other.minX) - 10
            else { continue }

            let x = min(band.minX, other.minX)
            let width = max(band.maxX, other.maxX) - x
            let height = max(band.height, other.height)
            let top = item.isTextHighlight == true ? band.maxY - height : other.midY - height / 2
            band = CGRect(x: x, y: top, width: width, height: height)
            overlappingIndices.append(idx)
        }

        guard !overlappingIndices.isEmpty else {
            items.append(item)
            return
        }

        for idx in overlappingIndices.reversed() {
            items.remove(at: idx)
        }
        var merged = item
        merged.setHorizontalMarker(band)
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
        pendingPenStrokes.removeAll()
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
            for sp in spotlights {
                ctx.setStrokeColor(sp.spotlightOutlineWidth == nil ? CGColor(gray: 1, alpha: 0.85) : sp.color.cgColor)
                ctx.setLineWidth(sp.spotlightOutlineWidth ?? 1.5)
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

        for erasure in item.erasures ?? [] {
            // Intersect successive inverse clips so overlapping eraser passes stay erased.
            let clip = ctx.boundingBoxOfClipPath
            guard !clip.isEmpty else { return }
            let outside = CGMutablePath()
            let erased = erasure.path
            outside.addRect(clip.union(erased.boundingBoxOfPath).insetBy(dx: -1, dy: -1))
            outside.addPath(erased)
            ctx.addPath(outside)
            ctx.clip(using: .evenOdd)
        }

        switch item.tool {
        case .select, .eraser:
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
            guard let path = arrowPath(from: item.startPoint, to: item.endPoint, lineWidth: item.lineWidth) else { return }
            ctx.setFillColor(item.color.cgColor)
            ctx.addPath(path)
            ctx.fillPath()

        case .pen:
            drawSmoothPath(points: item.points, lineWidth: item.lineWidth, color: item.color.cgColor, alpha: 1.0, in: ctx)

        case .highlighter:
            if let band = item.textHighlightBand {
                drawTextHighlight(band, color: item.color.cgColor, sourceImage: sourceImage, imageScale: imageScale, in: ctx)
            } else {
                ctx.setBlendMode(.multiply)
                drawSmoothPath(points: item.points, lineWidth: item.markerHeight, color: item.color.cgColor, alpha: 0.38, in: ctx)
            }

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

    static func arrowPath(from start: CGPoint, to end: CGPoint, lineWidth: CGFloat) -> CGPath? {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 3 else { return nil }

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

        return path
    }

    private static func drawTextHighlight(
        _ band: CGRect, color: CGColor, sourceImage: CGImage?, imageScale: CGFloat, in ctx: CGContext
    ) {
        guard band.width > 0, band.height > 0 else { return }
        var darkBackground = false
        if let sourceImage {
            let pixels = CoordinateConverter.viewLocalToImagePixelRect(
                localRect: band, scaleFactor: imageScale,
                imagePixelWidth: sourceImage.width, imagePixelHeight: sourceImage.height
            )
            if let patch = sourceImage.cropping(to: pixels) {
                darkBackground = sampleEdgeBackgroundLuminance(of: patch) < 0.38
            }
        }

        // Multiply preserves dark glyphs on paper, screen preserves light glyphs in dark mode.
        ctx.setBlendMode(darkBackground ? .screen : .multiply)
        let radius = min(band.height * 0.13, band.width / 4, 3)
        ctx.addPath(CGPath(roundedRect: band, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.clip()

        let strengths: [CGFloat] = darkBackground ? [0.12, 0.28, 0.26] : [0.12, 0.44, 0.39]
        let stops = strengths.map { color.copy(alpha: color.alpha * $0) ?? color }
        if let gradient = CGGradient(colorsSpace: color.colorSpace, colors: stops as CFArray, locations: [0, 0.35, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: band.midX, y: band.minY),
                                   end: CGPoint(x: band.midX, y: band.maxY), options: [])
        } else {
            ctx.setAlpha(strengths[1])
            ctx.setFillColor(color)
            ctx.fill(band)
        }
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

        ctx.addPath(smoothPath(points))
        ctx.strokePath()
    }

    static func smoothPath(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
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
        return path
    }

    private static func drawMosaic(
        item: AnnotationItem,
        sourceImage: CGImage?,
        imageScale: CGFloat,
        in ctx: CGContext
    ) {
        let rect = item.boundingRect
        guard rect.width >= 2, rect.height >= 2 else { return }
        if MosaicSticker.draw(item, in: ctx) { return }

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
            // Legacy masks retain their automatic grid size.
            let baseGray: CGFloat = isDarkBg ? 0.26 : 0.79
            ctx.setFillColor(CGColor(gray: baseGray, alpha: 1.0))
            ctx.fill(rect)

            let cell = item.mosaicPatternSize.map { max($0 / 2, 1) } ?? min(max(rect.height / 3, 4.5), 9)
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
                        // 深底保留清晰的像素格层次。
                        tone = 0.16 + norm * 0.25
                    } else {
                        // 浅底用中性灰，避免彩色图案抢走注意力。
                        tone = 0.64 + norm * 0.27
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
                let range = item.mosaicPatternSize.map { min(max($0 / 38, 0.1), 1) } ?? 1
                let dx = rect.width * range / 2
                let dy = rect.height * range / 2
                ctx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: rect.midX - dx, y: rect.midY - dy),
                    end: CGPoint(x: rect.midX + dx, y: rect.midY + dy),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            } else {
                ctx.setFillColor(c1)
                ctx.fill(rect)
            }
        default:
            break // Sticker styles are rendered before reading any source pixels.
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
        guard !item.text.isEmpty else { return }
        let layout = AnnotationTextLayout(item: item)

        ctx.saveGState()
        if let background = item.textBackgroundColor {
            ctx.setFillColor(background.cgColor)
            ctx.fill(layout.bounds)
        }

        ctx.textMatrix = .identity
        for (index, line) in layout.lines.enumerated() {
            ctx.saveGState()
            // Core Text uses an upright coordinate system within the flipped canvas.
            ctx.translateBy(x: item.startPoint.x, y: layout.baseline(for: index))
            ctx.scaleBy(x: 1, y: -1)
            ctx.textPosition = .zero
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    private static func drawStepBadge(item: AnnotationItem, in ctx: CGContext) {
        let radius = item.badgeRadius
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
        if item.stepBorderHidden != true {
            ctx.setStrokeColor(item.stepBorderColor?.cgColor ?? CGColor(gray: 1, alpha: 0.92))
            ctx.setLineWidth(radius * 0.08)
            ctx.strokeEllipse(in: circleRect)
        }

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
