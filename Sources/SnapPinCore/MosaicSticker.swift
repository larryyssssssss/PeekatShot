import Foundation
import CoreGraphics
import ImageIO

public enum MosaicSticker {
    private static let images: [MosaicStyle: CGImage] = {
        let folder = "MosaicStickers"
        let bundle = Bundle.main.url(forResource: folder, withExtension: nil) == nil ? Bundle.module : Bundle.main
        return Dictionary(uniqueKeysWithValues: MosaicStyle.allCases.compactMap { style in
            guard let url = bundle.url(forResource: style.rawValue, withExtension: "png", subdirectory: folder),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            return (style, image)
        })
    }()

    public static func image(for style: MosaicStyle) -> CGImage? { images[style] }

    public static var styles: [MosaicStyle] { MosaicStyle.allCases.filter { background(for: $0) != nil } }

    public static func background(for style: MosaicStyle) -> CGColor? {
        switch style {
        case .cat:     return CGColor(srgbRed: 1, green: 0.91, blue: 0.78, alpha: 1)
        case .paw:     return CGColor(srgbRed: 0.89, green: 0.86, blue: 0.98, alpha: 1)
        case .blossom: return CGColor(srgbRed: 1, green: 0.88, blue: 0.92, alpha: 1)
        case .star:    return CGColor(srgbRed: 0.86, green: 0.92, blue: 1, alpha: 1)
        case .bunny:   return CGColor(srgbRed: 0.92, green: 0.88, blue: 0.99, alpha: 1)
        case .bear:    return CGColor(srgbRed: 0.99, green: 0.90, blue: 0.80, alpha: 1)
        case .heart:   return CGColor(srgbRed: 1, green: 0.89, blue: 0.93, alpha: 1)
        case .bow:     return CGColor(srgbRed: 0.97, green: 0.88, blue: 0.96, alpha: 1)
        case .strawberry: return CGColor(srgbRed: 1, green: 0.93, blue: 0.87, alpha: 1)
        case .cherries: return CGColor(srgbRed: 1, green: 0.91, blue: 0.88, alpha: 1)
        case .cloud:   return CGColor(srgbRed: 0.83, green: 0.90, blue: 0.99, alpha: 1)
        case .moon:    return CGColor(srgbRed: 0.88, green: 0.89, blue: 0.99, alpha: 1)
        case .sparkles: return CGColor(srgbRed: 0.99, green: 0.93, blue: 0.79, alpha: 1)
        case .leaf:    return CGColor(srgbRed: 0.86, green: 0.95, blue: 0.89, alpha: 1)
        case .pixelate, .blur: return nil
        }
    }

    static func draw(_ item: AnnotationItem, in ctx: CGContext) -> Bool {
        guard let background = background(for: item.mosaicStyle) else { return false }
        let rect = item.boundingRect
        let cover = ctx.convertToUserSpace(ctx.convertToDeviceSpace(rect).integral)
        ctx.setFillColor(background)
        ctx.fill(cover)
        guard let image = image(for: item.mosaicStyle) else { return true }

        let size = max(item.mosaicPatternSize ?? AnnotationTool.mosaic.defaultWidth, 1) * 2
        let columns = max(1, Int(rect.width / size))
        let rows = max(1, Int(rect.height / size))
        let cellWidth = rect.width / CGFloat(columns)
        let cellHeight = rect.height / CGFloat(rows)
        let side = min(size, cellWidth, cellHeight) * 0.85
        let factor = side / CGFloat(max(image.width, image.height))
        let width = CGFloat(image.width) * factor
        let height = CGFloat(image.height) * factor

        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.interpolationQuality = .high
        for row in 0..<rows {
            let y = rect.minY + (CGFloat(row) + 0.5) * cellHeight
            for column in 0..<columns {
                let x = rect.minX + (CGFloat(column) + 0.5) * cellWidth
                ctx.saveGState()
                ctx.translateBy(x: x, y: y)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(image, in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))
                ctx.restoreGState()
            }
        }
        ctx.restoreGState()
        return true
    }
}
