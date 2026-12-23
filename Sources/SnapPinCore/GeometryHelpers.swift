import Foundation
import CoreGraphics

/// 坐标系统换算工具：
/// - AppKit 全局坐标：主屏左下角为原点 (0,0)，Y 轴向上
/// - Quartz / CoreGraphics / Accessibility 全局坐标：主屏左上角为原点 (0,0)，Y 轴向下
/// - Flipped View 局部坐标（isFlipped == true）：所属屏幕左上角为原点 (0,0)，Y 轴向下
public enum CoordinateConverter {
    /// 将 Quartz 全局矩形转换到某块屏幕的 Flipped View 局部坐标
    public static func quartzToViewLocal(
        quartzRect: CGRect,
        screenAppKitFrame: CGRect,
        primaryScreenHeight: CGFloat
    ) -> CGRect {
        let screenQuartzOrigin = CGPoint(
            x: screenAppKitFrame.origin.x,
            y: primaryScreenHeight - screenAppKitFrame.maxY
        )
        return CGRect(
            x: quartzRect.origin.x - screenQuartzOrigin.x,
            y: quartzRect.origin.y - screenQuartzOrigin.y,
            width: quartzRect.width,
            height: quartzRect.height
        )
    }

    /// 将 Flipped View 局部点转换为 Quartz 全局坐标点
    public static func viewLocalToQuartz(
        localPoint: CGPoint,
        screenAppKitFrame: CGRect,
        primaryScreenHeight: CGFloat
    ) -> CGPoint {
        let screenQuartzOrigin = CGPoint(
            x: screenAppKitFrame.origin.x,
            y: primaryScreenHeight - screenAppKitFrame.maxY
        )
        return CGPoint(
            x: screenQuartzOrigin.x + localPoint.x,
            y: screenQuartzOrigin.y + localPoint.y
        )
    }

    /// 将 Flipped View 局部矩形转换为 AppKit 全局屏幕坐标（用于定位悬浮窗口与工具栏）
    public static func viewLocalToAppKitGlobal(
        localRect: CGRect,
        screenAppKitFrame: CGRect
    ) -> CGRect {
        let globalX = screenAppKitFrame.origin.x + localRect.origin.x
        let globalY = screenAppKitFrame.maxY - localRect.maxY
        return CGRect(
            x: globalX,
            y: globalY,
            width: localRect.width,
            height: localRect.height
        )
    }

    /// 将 Flipped View 局部矩形按缩放倍率转换为 CGImage 像素裁剪矩形，并夹紧在图像边界内
    public static func viewLocalToImagePixelRect(
        localRect: CGRect,
        scaleFactor: CGFloat,
        imagePixelWidth: Int,
        imagePixelHeight: Int
    ) -> CGRect {
        let raw = CGRect(
            x: (localRect.minX * scaleFactor).rounded(.down),
            y: (localRect.minY * scaleFactor).rounded(.down),
            width: (localRect.width * scaleFactor).rounded(.up),
            height: (localRect.height * scaleFactor).rounded(.up)
        )
        let imageBounds = CGRect(x: 0, y: 0, width: CGFloat(imagePixelWidth), height: CGFloat(imagePixelHeight))
        return raw.intersection(imageBounds)
    }

    /// 由两点构造标准化非负矩形；可选按 Shift 约束为正方形
    public static func normalizedRect(from start: CGPoint, to end: CGPoint, square: Bool = false) -> CGRect {
        var dx = end.x - start.x
        var dy = end.y - start.y
        if square {
            let side = max(abs(dx), abs(dy))
            dx = dx >= 0 ? side : -side
            dy = dy >= 0 ? side : -side
        }
        let x = dx >= 0 ? start.x : start.x + dx
        let y = dy >= 0 ? start.y : start.y + dy
        return CGRect(x: x, y: y, width: abs(dx), height: abs(dy))
    }

    /// 将矩形限制在容器边界内（保持宽高，仅平移）
    public static func clampRect(_ rect: CGRect, inside bounds: CGRect) -> CGRect {
        var r = rect
        if r.width > bounds.width { r.size.width = bounds.width }
        if r.height > bounds.height { r.size.height = bounds.height }
        r.origin.x = min(max(r.origin.x, bounds.minX), bounds.maxX - r.width)
        r.origin.y = min(max(r.origin.y, bounds.minY), bounds.maxY - r.height)
        return r
    }
}

/// 选区 8 方向缩放控制点
public enum ResizeHandle: CaseIterable, Sendable {
    case topLeft, top, topRight
    case left, right
    case bottomLeft, bottom, bottomRight

    public func center(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft:     return CGPoint(x: rect.minX, y: rect.minY)
        case .top:         return CGPoint(x: rect.midX, y: rect.minY)
        case .topRight:    return CGPoint(x: rect.maxX, y: rect.minY)
        case .left:        return CGPoint(x: rect.minX, y: rect.midY)
        case .right:       return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomLeft:  return CGPoint(x: rect.minX, y: rect.maxY)
        case .bottom:      return CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }

    /// 拖动控制点更新矩形，支持跨越翻转并限制在容器边界内
    public func resizedRect(from original: CGRect, to point: CGPoint, bounds: CGRect) -> CGRect {
        let clampedX = min(max(point.x, bounds.minX), bounds.maxX)
        let clampedY = min(max(point.y, bounds.minY), bounds.maxY)
        var minX = original.minX
        var maxX = original.maxX
        var minY = original.minY
        var maxY = original.maxY

        switch self {
        case .topLeft:     minX = clampedX; minY = clampedY
        case .top:         minY = clampedY
        case .topRight:    maxX = clampedX; minY = clampedY
        case .left:        minX = clampedX
        case .right:       maxX = clampedX
        case .bottomLeft:  minX = clampedX; maxY = clampedY
        case .bottom:      maxY = clampedY
        case .bottomRight: maxX = clampedX; maxY = clampedY
        }

        let x = min(minX, maxX)
        let y = min(minY, maxY)
        let w = max(abs(maxX - minX), 4)
        let h = max(abs(maxY - minY), 4)
        return CGRect(x: x, y: y, width: w, height: h).intersection(bounds)
    }
}
