import Foundation
import CoreGraphics

/// 滚动长截图核心拼接引擎（纯 Swift 像素行指纹 + SAD 精确重叠检测）
/// 比较相邻视口，避开固定栏，在可靠重叠区中间拼接。
public enum ImageStitcher {
    public struct StitchResult: Sendable {
        public let image: CGImage
        public let addedPixels: Int
        public let matchedOverlap: Int
        public let seamY: Int
    }

    public enum Direction: Hashable, Sendable { case up, down }
    public enum Outcome: Sendable {
        case joined(StitchResult)
        case unchanged, unmatched, invalidSize, limit, renderFailed
    }

    public static func appendVertically(base: CGImage, nextFrame: CGImage) -> StitchResult? {
        if case .joined(let result) = stitch(base: base, nextFrame: nextFrame) { return result }
        return nil
    }

    /// previous 保留真实上一帧，避免把合成结果中已去掉的固定栏当作内容变化。
    public static func stitch(base: CGImage, nextFrame: CGImage, previous: CGImage? = nil,
                              direction: Direction = .down, maxHeight: Int = 24_000) -> Outcome {
        let w = nextFrame.width, h = nextFrame.height
        guard base.width == w, base.height >= h, w >= 16, h >= 40 else { return .invalidSize }
        let edge = CGRect(x: 0, y: direction == .down ? base.height - h : 0, width: w, height: h)
        guard let prior = previous ?? base.cropping(to: edge), prior.width == w, prior.height == h,
              let old = extractLumaRows(from: prior), let new = extractLumaRows(from: nextFrame)
        else { return .renderFailed }
        let a = direction == .down ? old : new
        let b = direction == .down ? new : old
        let margin = max(h / 7, 4)
        let minMatch = max(h / 6, 12)
        let maxShift = h - 2 * margin - minMatch
        let baseline = meanAbsoluteDiff(a: a, aStartRow: margin, b: b, bStartRow: margin, rowCount: h - 2 * margin)
        if baseline < 0.4 { return .unchanged }

        // 每个整数偏移采样多处，避免只靠单个空白条带或跳过奇数行。
        var candidates: [(shift: Int, score: Double)] = []
        for shift in 1...maxShift {
            let length = h - 2 * margin - shift
            var sampled = 0.0
            for i in 0..<16 {
                let row = margin + (i * (length - 1)) / 15
                sampled += meanAbsoluteDiff(a: a, aStartRow: row + shift, b: b, bStartRow: row, rowCount: 1)
            }
            if sampled / 16 < min(9, baseline) { candidates.append((shift, sampled / 16)) }
        }
        candidates.sort { $0.score < $1.score }
        var best: (shift: Int, score: Double)?
        for candidate in candidates.prefix(16) {
            let shift = candidate.shift
            let score = meanAbsoluteDiff(a: a, aStartRow: margin + shift, b: b, bStartRow: margin,
                                         rowCount: h - 2 * margin - shift)
            guard score < min(7.5, baseline * 0.7) else { continue }
            if let prior = best, abs(score - prior.score) < 0.05, abs(shift - prior.shift) > 2,
               score < 0.05 { return .unmatched }
            if best == nil || score < best!.score { best = (shift, score) }
        }
        guard let shift = best?.shift else { return .unmatched }
        let finalH = base.height + shift
        guard finalH <= maxHeight, w <= 96_000_000 / finalH else { return .limit }
        let overlap = h - shift
        let top = direction == .down ? base : nextFrame
        let bottom = direction == .down ? nextFrame : base
        let seam = top.height - overlap / 2
        let crop = overlap - overlap / 2
        guard let image = composeVertical(topImage: top, keepTopHeight: seam,
                                          bottomImage: bottom, bottomCropTopY: crop,
                                          bottomCropHeight: bottom.height - crop) else { return .renderFailed }
        return .joined(StitchResult(image: image, addedPixels: shift, matchedOverlap: overlap, seamY: seam))
    }

    // MARK: - Internal Helpers

    private struct LumaGrid {
        let cols: Int
        let height: Int
        let pixels: [UInt8]
    }

    /// 将图像水平降采样到最多 96 列灰度图，使单帧比对在 < 2ms 内完成
    private static func extractLumaRows(from image: CGImage) -> LumaGrid? {
        let cols = min(image.width, 96)
        let h = image.height
        var buf = [UInt8](repeating: 0, count: cols * h)
        let cs = CGColorSpaceCreateDeviceGray()
        let ok: Bool = buf.withUnsafeMutableBytes { ptr in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: cols,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: cols,
                    space: cs,
                    bitmapInfo: CGImageAlphaInfo.none.rawValue
                  )
            else { return false }
            ctx.interpolationQuality = .low
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: cols, height: h))
            return true
        }
        guard ok else { return nil }
        return LumaGrid(cols: cols, height: h, pixels: buf)
    }

    private static func meanAbsoluteDiff(
        a: LumaGrid, aStartRow: Int,
        b: LumaGrid, bStartRow: Int,
        rowCount: Int
    ) -> Double {
        let cols = a.cols
        // 避开最左侧 6% 和最右侧 8%（滚动条区域经常变化，剔除后对齐更稳）
        let cStart = max(cols / 16, 1)
        let cEnd = max(cols - cols / 12, cStart + 1)
        var sum = 0
        var count = 0
        for r in 0..<rowCount {
            let aOff = (aStartRow + r) * cols
            let bOff = (bStartRow + r) * cols
            for c in cStart..<cEnd {
                sum += abs(Int(a.pixels[aOff + c]) - Int(b.pixels[bOff + c]))
                count += 1
            }
        }
        return count > 0 ? Double(sum) / Double(count) : 255.0
    }

    private static func composeVertical(
        topImage: CGImage,
        keepTopHeight: Int,
        bottomImage: CGImage,
        bottomCropTopY: Int,
        bottomCropHeight: Int
    ) -> CGImage? {
        let w = topImage.width
        let outH = keepTopHeight + bottomCropHeight
        let colorSpace = topImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        guard let topCropped = topImage.cropping(to: CGRect(x: 0, y: 0, width: w, height: keepTopHeight)),
              let bottomCropped = bottomImage.cropping(to: CGRect(x: 0, y: bottomCropTopY, width: w, height: bottomCropHeight)),
              let ctx = CGContext(
                data: nil,
                width: w,
                height: outH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: bitmapInfo
              )
        else { return nil }

        // CGContext 坐标系原点在左下角：topCropped 绘在上方，bottomCropped 绘在下方
        ctx.draw(bottomCropped, in: CGRect(x: 0, y: 0, width: w, height: bottomCropHeight))
        ctx.draw(topCropped, in: CGRect(x: 0, y: bottomCropHeight, width: w, height: keepTopHeight))
        return ctx.makeImage()
    }
}
