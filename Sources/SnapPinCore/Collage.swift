import CoreGraphics
import Foundation

/// Native pixels, top to bottom or left to right. Reject oversized canvases before allocation.
public enum Collage {
    public static let pixelLimit = 32_000_000

    public static func layout(_ sizes: [CGSize], horizontal: Bool, gap: Int) -> (size: CGSize, frames: [CGRect])? {
        guard (1...64).contains(sizes.count), (0...256).contains(gap),
              sizes.allSatisfy({ (1...32768).contains($0.width) && (1...32768).contains($0.height) }) else { return nil }
        let space = CGFloat(gap * (sizes.count - 1))
        let w = horizontal ? sizes.reduce(space) { $0 + $1.width } : sizes.map(\.width).max()!
        let h = horizontal ? sizes.map(\.height).max()! : sizes.reduce(space) { $0 + $1.height }
        guard w <= 32768, h <= 32768, w * h <= CGFloat(pixelLimit) else { return nil }
        var cursor: CGFloat = 0
        let frames = sizes.map { size -> CGRect in
            defer { cursor += (horizontal ? size.width : size.height) + CGFloat(gap) }
            return CGRect(x: horizontal ? cursor : floor((w-size.width)/2),
                          y: horizontal ? floor((h-size.height)/2) : h-cursor-size.height,
                          width: size.width, height: size.height)
        }
        return (CGSize(width: w, height: h), frames)
    }

    public static func render(_ images: [CGImage], horizontal: Bool, gap: Int, background: CGColor?) -> CGImage? {
        let sizes = images.map { CGSize(width: $0.width, height: $0.height) }
        guard let plan = layout(sizes, horizontal: horizontal, gap: gap),
              let ctx = CGContext(data: nil, width: Int(plan.size.width), height: Int(plan.size.height),
                                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let bounds = CGRect(origin: .zero, size: plan.size)
        ctx.clear(bounds)
        if let background { ctx.setFillColor(background); ctx.fill(bounds) }
        for (image, rect) in zip(images, plan.frames) { ctx.draw(image, in: rect) }
        return ctx.makeImage()
    }
}
