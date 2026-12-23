import Foundation
import SnapPinCore

/// 仅在当前进程记录坐标，不保存屏幕内容。显示模式或缩放改变后需重新框选。
struct LastCaptureRegion {
    let displayID: UInt32
    let size: CGSize
    let scale: CGFloat
    let rect: CGRect

    func restore(displayID: UInt32, bounds: CGRect, scale: CGFloat) -> CGRect? {
        guard self.displayID == displayID, self.size == bounds.size, self.scale == scale,
              rect.width >= 2, rect.height >= 2, bounds.contains(rect) else { return nil }
        return rect
    }
}

struct RedactionMark {
    let category: SensitiveCategory
    let annotation: AnnotationItem

    init?(category: SensitiveCategory, normalized: CGRect, selection: CGRect, color: RGBAColor) {
        let box = normalized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !box.isEmpty else { return nil }
        let raw = CGRect(x: selection.minX + selection.width * box.minX,
                         y: selection.minY + selection.height * box.minY,
                         width: selection.width * box.width, height: selection.height * box.height)
        let padded = raw.insetBy(dx: -2, dy: -1).intersection(selection)
        guard padded.width >= 2, padded.height >= 2 else { return nil }
        self.category = category
        annotation = AnnotationItem(tool: .mosaic, color: color, lineWidth: 3.5,
                                    startPoint: padded.origin,
                                    endPoint: CGPoint(x: padded.maxX, y: padded.maxY),
                                    mosaicStyle: .pixelate)
    }
}
