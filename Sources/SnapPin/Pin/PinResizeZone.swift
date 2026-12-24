import AppKit

enum PinResizeZone: Equatable {
    case topLeft, topRight, bottomLeft, bottomRight
    case left, right, top, bottom

    static func hit(at point: CGPoint, in bounds: CGRect) -> Self? {
        guard bounds.contains(point) else { return nil }
        let corner = min(15, bounds.width / 3, bounds.height / 3)
        let edge = min(10, corner)
        let left = point.x - bounds.minX
        let right = bounds.maxX - point.x
        let top = bounds.maxY - point.y
        let bottom = point.y - bounds.minY

        if left <= corner && top <= corner { return .topLeft }
        if right <= corner && top <= corner { return .topRight }
        if left <= corner && bottom <= corner { return .bottomLeft }
        if right <= corner && bottom <= corner { return .bottomRight }
        if left <= edge { return .left }
        if right <= edge { return .right }
        if top <= edge { return .top }
        if bottom <= edge { return .bottom }
        return nil
    }

    private var direction: CGVector {
        switch self {
        case .topLeft: CGVector(dx: -1, dy: 1)
        case .topRight: CGVector(dx: 1, dy: 1)
        case .bottomLeft: CGVector(dx: -1, dy: -1)
        case .bottomRight: CGVector(dx: 1, dy: -1)
        case .left: CGVector(dx: -1, dy: 0)
        case .right: CGVector(dx: 1, dy: 0)
        case .top: CGVector(dx: 0, dy: 1)
        case .bottom: CGVector(dx: 0, dy: -1)
        }
    }

    func resized(_ frame: CGRect, by delta: CGPoint) -> CGRect {
        let x = direction.dx
        let y = direction.dy
        let dx = x * frame.width
        let dy = y * frame.height
        let scaleChange = (delta.x * dx + delta.y * dy) / (dx * dx + dy * dy)
        let scale = max(1 + scaleChange, 48 / frame.width, 32 / frame.height)
        let width = frame.width * scale
        let height = frame.height * scale
        return CGRect(
            x: frame.minX - (1 - x) * (width - frame.width) / 2,
            y: frame.minY - (1 - y) * (height - frame.height) / 2,
            width: width, height: height
        )
    }

    @MainActor
    var cursor: NSCursor {
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition = switch self {
            case .topLeft: .topLeft
            case .topRight: .topRight
            case .bottomLeft: .bottomLeft
            case .bottomRight: .bottomRight
            case .left: .left
            case .right: .right
            case .top: .top
            case .bottom: .bottom
            }
            return .frameResize(position: position, directions: .all)
        }
        switch self {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        case .topLeft, .bottomRight: return Self.descendingCursor
        case .topRight, .bottomLeft: return Self.ascendingCursor
        }
    }

    @MainActor private static let ascendingCursor = diagonalCursor(angle: .pi / 4)
    @MainActor private static let descendingCursor = diagonalCursor(angle: -.pi / 4)

    @MainActor
    private static func diagonalCursor(angle: CGFloat) -> NSCursor {
        let size = CGSize(width: 24, height: 24)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            context.translateBy(x: center.x, y: center.y)
            context.rotate(by: angle)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: -10, y: 0))
            path.addLine(to: CGPoint(x: 10, y: 0))
            for direction: CGFloat in [-1, 1] {
                path.move(to: CGPoint(x: direction * 5, y: -4))
                path.addLine(to: CGPoint(x: direction * 10, y: 0))
                path.addLine(to: CGPoint(x: direction * 5, y: 4))
            }
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setStrokeColor(NSColor.white.cgColor)
            context.setLineWidth(4)
            context.addPath(path)
            context.strokePath()
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(2)
            context.addPath(path)
            context.strokePath()
            return true
        }
        return NSCursor(image: image, hotSpot: center)
    }
}

struct PinGeometry {
    static let cornerReach: CGFloat = 17
    static let padding: CGFloat = 25

    var size: CGSize
    var angle: CGFloat = 0

    var imageRect: CGRect {
        CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
    }

    var rotatedSize: CGSize {
        imageRect.applying(CGAffineTransform(rotationAngle: angle)).size
    }

    var rotationZones: [CGRect] {
        let reach = Self.cornerReach
        return [imageRect.minX, imageRect.maxX].flatMap { x in
            [imageRect.minY, imageRect.maxY].map { y in
                CGRect(x: x - reach, y: y - reach, width: reach * 2, height: reach * 2)
            }
        }
    }

    func local(_ offset: CGPoint) -> CGPoint {
        offset.applying(CGAffineTransform(rotationAngle: -angle))
    }

    func screen(_ offset: CGPoint) -> CGPoint {
        offset.applying(CGAffineTransform(rotationAngle: angle))
    }

    func isRotationZone(_ point: CGPoint) -> Bool {
        !imageRect.contains(point) && rotationZones.contains { $0.contains(point) }
    }

    func windowFrame(center: CGPoint) -> CGRect {
        let size = rotatedSize
        return CGRect(x: center.x - size.width / 2 - Self.padding, y: center.y - size.height / 2 - Self.padding,
                      width: size.width + 2 * Self.padding, height: size.height + 2 * Self.padding)
    }

    func rotating(from start: CGPoint, to end: CGPoint) -> CGFloat {
        let delta = atan2(end.y, end.x) - atan2(start.y, start.x)
        return Self.normalized(angle + delta)
    }

    static func normalized(_ angle: CGFloat) -> CGFloat {
        let normalized = angle.remainder(dividingBy: 2 * .pi)
        return abs(normalized) < 0.000_001 ? 0 : normalized
    }
}

extension PinResizeZone {
    @MainActor
    func cursor(at angle: CGFloat) -> NSCursor {
        // Choose the closest system resize direction after the image rotates.
        let facing = atan2(direction.dy, direction.dx) + angle
        let octant = Int((facing / (.pi / 4)).rounded())
        let positions: [Self] = [.right, .topRight, .top, .topLeft, .left, .bottomLeft, .bottom, .bottomRight]
        return positions[(octant % 8 + 8) % 8].cursor
    }

    @MainActor
    static let rotationCursor: NSCursor = {
        let size = CGSize(width: 24, height: 24)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let path = CGMutablePath()
            path.addArc(center: center, radius: 7, startAngle: -.pi / 2, endAngle: .pi * 1.15, clockwise: false)
            let tip = CGPoint(x: center.x - 7 * cos(.pi * 0.15), y: center.y - 7 * sin(.pi * 0.15))
            path.move(to: CGPoint(x: tip.x - 1.5, y: tip.y + 5.5))
            path.addLine(to: tip)
            path.addLine(to: CGPoint(x: tip.x + 5.5, y: tip.y + 0.7))
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setStrokeColor(NSColor.white.cgColor)
            context.setLineWidth(4)
            context.addPath(path)
            context.strokePath()
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(2)
            context.addPath(path)
            context.strokePath()
            return true
        }
        return NSCursor(image: image, hotSpot: center)
    }()
}
