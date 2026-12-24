import Foundation
import CoreGraphics

public struct AnnotationErasure: Codable, Equatable, Sendable {
    public var points: [CGPoint]
    public var radius: CGFloat
    public var verticalRadius: CGFloat

    public init(at point: CGPoint, radius: CGFloat) {
        points = [point]
        self.radius = radius
        verticalRadius = radius
    }

    var path: CGPath {
        let aspect = verticalRadius / radius
        var scale = CGAffineTransform(scaleX: 1, y: aspect)
        let line = CGMutablePath()
        guard let first = points.first else { return line }
        if points.count == 1 {
            line.addEllipse(in: CGRect(x: first.x - radius, y: first.y / aspect - radius,
                                      width: radius * 2, height: radius * 2))
            return line.copy(using: &scale) ?? line
        }
        line.move(to: CGPoint(x: first.x, y: first.y / aspect))
        for point in points.dropFirst() {
            line.addLine(to: CGPoint(x: point.x, y: point.y / aspect))
        }
        let outline = line.copy(strokingWithWidth: radius * 2, lineCap: .round, lineJoin: .round, miterLimit: 1)
        let scaled = outline.copy(using: &scale) ?? outline
        return scaled.normalized(using: .winding)
    }
}

extension AnnotationTool {
    public static let defaultColor = RGBAColor(r: 255, g: 59, b: 48)
    public var initialColor: RGBAColor {
        self == .highlighter ? RGBAColor(r: 255, g: 204, b: 0) : Self.defaultColor
    }

    public var widths: [CGFloat] {
        switch self {
        case .arrow: return [6, 10, 15, 18, 22]
        case .eraser: return [8, 16, 22, 28, 44]
        case .stepNumber: return [11, 14, 18, 23, 30]
        case .highlighter: return [10, 16, 24, 34, 45]
        case .mosaic: return [8, 12, 18, 26, 38]
        default: return [2, 3.5, 6, 8, 10]
        }
    }

    public var defaultWidth: CGFloat { self == .arrow ? widths[0] : widths[1] }

    var canErase: Bool {
        switch self {
        case .rectangle, .ellipse, .arrow, .pen, .highlighter, .mosaic, .text, .stepNumber, .ruler: return true
        default: return false
        }
    }
}

extension AnnotationItem {
    fileprivate var erasingRegion: CGPath {
        let rect = boundingRect
        if tool == .arrow, let path = AnnotationRenderer.arrowPath(from: startPoint, to: endPoint, lineWidth: lineWidth) {
            return path
        }
        switch tool {
        case .rectangle, .ellipse:
            let path = tool == .ellipse ? CGPath(ellipseIn: rect, transform: nil) : CGPath(rect: rect, transform: nil)
            return isFilled ? path : path.copy(strokingWithWidth: lineWidth, lineCap: .round, lineJoin: .round, miterLimit: 1)
        case .pen, .highlighter:
            if let band = textHighlightBand { return CGPath(rect: band, transform: nil) }
            let width = tool == .highlighter ? markerHeight : lineWidth
            if points.count == 1, let point = points.first {
                return CGPath(ellipseIn: CGRect(x: point.x - width / 2, y: point.y - width / 2,
                                                width: width, height: width), transform: nil)
            }
            return AnnotationRenderer.smoothPath(points).copy(strokingWithWidth: width,
                lineCap: .round, lineJoin: .round, miterLimit: 1)
        case .spotlight:
            let corner = min(8, min(rect.width, rect.height) * 0.2)
            let outline = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
            let width = max(spotlightOutlineWidth ?? 1.5, 6)
            return outline.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
        default:
            return CGPath(rect: rect, transform: nil)
        }
    }

    public var badgeRadius: CGFloat { stepRadius ?? max(12 + lineWidth * 1.8, 14) }

    public mutating func transformErasures(
        scaleX: CGFloat, scaleY: CGFloat, point: (CGPoint) -> CGPoint
    ) {
        guard let erasures else { return }
        self.erasures = erasures.map { stroke in
            var result = stroke
            result.points = stroke.points.map(point)
            result.radius *= abs(scaleX)
            result.verticalRadius *= abs(scaleY)
            return result
        }
    }

    public mutating func applyWidth(_ width: CGFloat, viewScale: CGFloat) {
        let oldRadius = badgeRadius
        lineWidth = width * viewScale
        switch tool {
        case .text: fontSize = (14 + width * 2.2) * viewScale
        case .stepNumber:
            let radius = width * viewScale
            resizeBadge(by: radius / max(oldRadius, 1))
            stepRadius = radius
        case .highlighter:
            if let band = textHighlightBand {
                let height = width * viewScale
                setHorizontalMarker(CGRect(x: band.minX, y: band.maxY - height, width: band.width, height: height))
            } else {
                highlighterHeight = width * viewScale
            }
        case .mosaic: mosaicPatternSize = width * viewScale
        case .spotlight: spotlightOutlineWidth = lineWidth
        default: break
        }
    }

    public mutating func resizeBadge(by ratio: CGFloat) {
        let center = startPoint
        func resize(_ point: CGPoint) -> CGPoint {
            CGPoint(x: center.x + (point.x - center.x) * ratio, y: center.y + (point.y - center.y) * ratio)
        }
        endPoint = resize(endPoint)
        transformErasures(scaleX: ratio, scaleY: ratio, point: resize)
    }
}

extension AnnotationDocument {
    public func previewErasing(_ stroke: AnnotationErasure) -> [AnnotationItem] {
        let path = stroke.path
        let area = path.boundingBoxOfPath
        return items.compactMap { item in
            let hitMargin = max(item.lineWidth, item.spotlightOutlineWidth ?? 6)
            guard item.boundingRect.insetBy(dx: -hitMargin, dy: -hitMargin).intersects(area) else {
                return item
            }
            if item.tool == .spotlight {
                return item.erasingRegion.intersects(path, using: .winding) ? nil : item
            }
            guard item.tool.canErase,
                  item.erasingRegion.intersects(path, using: .winding)
            else { return item }
            var erased = item
            erased.erasures = (item.erasures ?? []) + [stroke]
            return erased
        }
    }

    public func erase(_ stroke: AnnotationErasure) {
        replaceItems(with: previewErasing(stroke))
    }

    public func editItem(id: UUID, _ mutate: (inout AnnotationItem) -> Void) {
        guard let original = item(withID: id) else { return }
        var edited = original
        mutate(&edited)
        guard edited != original else { return }
        beginMutatingItem()
        updateItem(id: id) { $0 = edited }
    }
}
