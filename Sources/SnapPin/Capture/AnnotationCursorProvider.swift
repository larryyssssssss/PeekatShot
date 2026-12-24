import AppKit
import SnapPinCore

@MainActor
enum AnnotationCursorProvider {
    private struct Key: Hashable {
        let diameter: Int
        let showCenterDot: Bool
    }

    private static var circles: [Key: NSCursor] = [:]

    static func cursor(for tool: AnnotationTool, lineWidth: CGFloat, viewScale: CGFloat = 1,
                       selectionCursor: NSCursor = .arrow) -> NSCursor {
        switch tool {
        case .select: return selectionCursor
        case .text: return .iBeam
        case .rectangle, .ellipse, .arrow, .spotlight, .ruler, .mosaic: return .crosshair
        case .pen, .highlighter, .eraser, .stepNumber:
            // Width is in document units. Only the badge stores a radius.
            let diameter = lineWidth * (tool == .stepNumber ? 2 : 1) / viewScale
            return brushCircleCursor(diameter: diameter, showCenterDot: tool == .stepNumber || diameter < 8)
        }
    }

    static func brushCircleCursor(diameter: CGFloat, showCenterDot: Bool) -> NSCursor {
        let key = Key(diameter: Int(min(64, max(8, diameter)).rounded()), showCenterDot: showCenterDot)
        if let cached = circles[key] { return cached }

        let side = CGFloat(key.diameter)
        let center = CGPoint(x: side / 2, y: side / 2)
        let image = NSImage(size: CGSize(width: side, height: side), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setLineWidth(1)
            context.setStrokeColor(NSColor.black.cgColor)
            context.strokeEllipse(in: rect.insetBy(dx: 0.5, dy: 0.5))
            context.setStrokeColor(NSColor.white.cgColor)
            context.strokeEllipse(in: rect.insetBy(dx: 1.5, dy: 1.5))
            if showCenterDot {
                let dot = CGRect(x: center.x - 1, y: center.y - 1, width: 2, height: 2)
                context.setFillColor(NSColor.black.cgColor)
                context.fillEllipse(in: dot)
                context.strokeEllipse(in: dot)
            }
            return true
        }
        let cursor = NSCursor(image: image, hotSpot: center)
        circles[key] = cursor
        return cursor
    }
}
