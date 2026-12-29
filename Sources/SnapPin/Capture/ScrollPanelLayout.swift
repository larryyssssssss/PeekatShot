import CoreGraphics
import SnapPinCore

/// All rectangles use AppKit screen coordinates (including negative display origins).
enum ScrollPanelLayout {
    static let size = CGSize(width: 258, height: 360)

    static func placement(beside region: CGRect, visible: CGRect) -> CGRect {
        let gap: CGFloat = 14
        let centeredX = region.midX - size.width / 2
        let centeredY = region.midY - size.height / 2
        let positions = [
            CGPoint(x: region.maxX + gap, y: centeredY),
            CGPoint(x: region.minX - gap - size.width, y: centeredY),
            CGPoint(x: centeredX, y: region.minY - gap - size.height),
            CGPoint(x: centeredX, y: region.maxY + gap)
        ]
        var best = CGRect.zero
        var leastOverlap = CGFloat.infinity
        let padded = region.insetBy(dx: -gap, dy: -gap)
        for origin in positions {
            let frame = CoordinateConverter.clampRect(CGRect(origin: origin, size: size), inside: visible)
            let overlap = frame.intersection(padded)
            let area = overlap.width * overlap.height
            if area < leastOverlap {
                best = frame
                leastOverlap = area
            }
        }
        return best
    }

    /// Keep auto-scroll targeting the content even after the HUD is dragged over its center.
    static func scrollPoint(in region: CGRect, avoiding panel: CGRect) -> CGPoint? {
        let center = CGPoint(x: region.midX, y: region.midY)
        let obstacle = panel.insetBy(dx: -12, dy: -12)
        guard obstacle.contains(center) else { return center }
        let strips = [
            CGRect(x: region.minX, y: region.minY, width: max(0, obstacle.minX - region.minX), height: region.height),
            CGRect(x: obstacle.maxX, y: region.minY, width: max(0, region.maxX - obstacle.maxX), height: region.height),
            CGRect(x: region.minX, y: region.minY, width: region.width, height: max(0, obstacle.minY - region.minY)),
            CGRect(x: region.minX, y: obstacle.maxY, width: region.width, height: max(0, region.maxY - obstacle.maxY))
        ]
        guard let space = strips.filter({ $0.width >= 8 && $0.height >= 8 })
            .max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
        return CGPoint(x: space.midX, y: space.midY)
    }
}
