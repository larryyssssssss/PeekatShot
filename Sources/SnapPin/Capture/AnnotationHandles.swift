import AppKit
import SnapPinCore

enum AnnotationHandle {
    case start, end, topLeft, topRight, bottomLeft, bottomRight, badgeSize

    var cursor: NSCursor {
        self == .badgeSize ? .resizeLeftRight : .crosshair
    }

    static func points(for item: AnnotationItem) -> [(Self, CGPoint)] {
        let bounds = item.boundingRect
        switch item.tool {
        case .arrow, .ruler:
            return [(.start, item.startPoint), (.end, item.endPoint)]
        case .stepNumber:
            let sizePoint = CGPoint(x: item.startPoint.x + item.badgeRadius, y: item.startPoint.y)
            var points: [(Self, CGPoint)] = [(.badgeSize, sizePoint)]
            if hypot(item.endPoint.x - item.startPoint.x, item.endPoint.y - item.startPoint.y) > item.badgeRadius * 1.15 {
                points.append((.end, item.endPoint))
            }
            return points
        case .text:
            return [(.bottomRight, CGPoint(x: bounds.maxX, y: bounds.maxY))]
        case .rectangle, .ellipse, .mosaic, .spotlight, .pen, .highlighter:
            return [
                (.topLeft, CGPoint(x: bounds.minX, y: bounds.minY)),
                (.topRight, CGPoint(x: bounds.maxX, y: bounds.minY)),
                (.bottomLeft, CGPoint(x: bounds.minX, y: bounds.maxY)),
                (.bottomRight, CGPoint(x: bounds.maxX, y: bounds.maxY))
            ]
        default:
            return []
        }
    }

    static func hit(at point: CGPoint, item: AnnotationItem, scale: CGFloat) -> Self? {
        points(for: item).compactMap { handle, position -> (Self, CGFloat)? in
            let distance = hypot(point.x - position.x, point.y - position.y)
            return distance <= 7 * scale ? (handle, distance) : nil
        }.min { $0.1 < $1.1 }?.0
    }

    static func draw(item: AnnotationItem, in context: CGContext, scale: CGFloat) {
        context.saveGState()
        context.setLineDash(phase: 0, lengths: [])
        context.setFillColor(NSColor.white.cgColor)
        context.setLineWidth(scale)
        for (_, point) in points(for: item) {
            let radius = 3.5 * scale
            let dot = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
            context.fillEllipse(in: dot)
            context.strokeEllipse(in: dot)
        }
        context.restoreGState()
    }

    func resize(_ original: AnnotationItem, by delta: CGPoint, scale: CGFloat) -> AnnotationItem {
        var item = original
        switch self {
        case .start, .end:
            let endpoint = self == .start ? original.startPoint : original.endPoint
            let anchor = self == .start ? original.endPoint : original.startPoint
            let next = CGPoint(x: endpoint.x + delta.x, y: endpoint.y + delta.y)
            let oldLength = hypot(endpoint.x - anchor.x, endpoint.y - anchor.y)
            let newLength = hypot(next.x - anchor.x, next.y - anchor.y)
            guard newLength >= 3 * scale else { return item }
            if self == .start { item.startPoint = next } else { item.endPoint = next }
            if oldLength > 0 {
                let ratio = newLength / oldLength
                let angle = atan2(next.y - anchor.y, next.x - anchor.x) - atan2(endpoint.y - anchor.y, endpoint.x - anchor.x)
                let cosine = cos(angle) * ratio
                let sine = sin(angle) * ratio
                item.transformErasures(scaleX: ratio, scaleY: ratio) {
                    let x = $0.x - anchor.x
                    let y = $0.y - anchor.y
                    return CGPoint(x: anchor.x + x * cosine - y * sine, y: anchor.y + x * sine + y * cosine)
                }
            }
        case .badgeSize:
            let radius = max(8 * scale, item.badgeRadius + delta.x)
            item.resizeBadge(by: radius / item.badgeRadius)
            item.stepRadius = radius
        default:
            let bounds = original.boundingRect
            let left = self == .topLeft || self == .bottomLeft
            let top = self == .topLeft || self == .topRight
            let anchor = CGPoint(x: left ? bounds.maxX : bounds.minX, y: top ? bounds.maxY : bounds.minY)
            let width = max(bounds.width, 1)
            let height = max(bounds.height, 1)
            let xScale = max(4 * scale, width + (left ? -delta.x : delta.x)) / width
            let yScale = max(4 * scale, height + (top ? -delta.y : delta.y)) / height
            if item.tool == .text {
                let size = max(8 * scale, item.fontSize * yScale)
                let ratio = size / item.fontSize
                let origin = item.startPoint
                item.transformErasures(scaleX: ratio, scaleY: ratio) {
                    CGPoint(x: origin.x + ($0.x - origin.x) * ratio, y: origin.y + ($0.y - origin.y) * ratio)
                }
                item.fontSize = size
            } else {
                func resize(_ point: CGPoint) -> CGPoint {
                    CGPoint(x: anchor.x + (point.x - anchor.x) * xScale, y: anchor.y + (point.y - anchor.y) * yScale)
                }
                item.startPoint = resize(item.startPoint)
                item.endPoint = resize(item.endPoint)
                item.points = item.points.map(resize)
                item.transformErasures(scaleX: xScale, scaleY: yScale, point: resize)
            }
        }
        return item
    }
}

extension MarkerHandle {
    var cursor: NSCursor {
        switch self {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        }
    }
}

extension AnnotationDocument {
    func movableItem(at point: CGPoint, selectedID: UUID?, scale: CGFloat) -> AnnotationItem? {
        if let hit = hitTestTopmost(at: point), let item = item(withID: hit) { return item }
        guard let selectedID, let item = item(withID: selectedID) else { return nil }
        return item.selectionFrame(scale: scale).contains(point) ? item : nil
    }
}

extension AnnotationItem {
    func selectionFrame(scale: CGFloat) -> CGRect {
        boundingRect.insetBy(dx: -4 * scale, dy: -4 * scale)
    }
}

func drawEraserCursor(in context: CGContext, at point: CGPoint, radius: CGFloat, scale: CGFloat) {
    let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
    context.saveGState()
    context.setStrokeColor(NSColor.black.withAlphaComponent(0.7).cgColor)
    context.setLineWidth(3 * scale)
    context.strokeEllipse(in: rect)
    context.setStrokeColor(NSColor.white.cgColor)
    context.setLineWidth(scale)
    context.strokeEllipse(in: rect)
    context.restoreGState()
}
