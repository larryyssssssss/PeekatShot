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
        guard let movement = displacement(from: a, to: b) else { return .unmatched }
        if movement == 0 { return .unchanged }
        let shift = movement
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

    // Match changes between adjacent rows. Blank rows contribute no evidence,
    // even when large areas of white in two unrelated frames line up exactly.
    private static func displacement(from a: LumaGrid, to b: LumaGrid) -> Int? {
        let h = a.height
        let delta = (0..<h).map { meanAbsoluteDiff(a: a, aStartRow: $0, b: b, bStartRow: $0, rowCount: 1) }
        // Trim stationary headers and footers only where the two frames agree.
        let start = delta.prefix(h / 5).prefix { $0 < 0.5 }.count
        let end = h - delta.suffix(h / 5).reversed().prefix { $0 < 0.5 }.count
        let baseline = delta[start..<end].reduce(0, +) / Double(end - start)
        guard baseline >= 0.35 else { return 0 }
        let maxShift = min(h * 3 / 4, end - start - max(12, h / 6))
        guard maxShift > 0 else { return nil }

        func edges(_ grid: LumaGrid) -> [Double] {
            (0..<(h - 1)).map { meanAbsoluteDiff(a: grid, aStartRow: $0, b: grid, bStartRow: $0 + 1, rowCount: 1) }
        }
        let old = edges(a), new = edges(b)
        var candidates: [(shift: Int, error: Double)] = []
        for shift in 1...maxShift {
            var error = 0.0, signal = 0.0
            for y in start..<(end - shift - 1) {
                let x = old[y + shift], z = new[y]
                error += abs(x - z)
                signal += x + z
            }
            if signal > 4, error < signal * 0.55 {
                candidates.append((shift, error / signal))
            }
        }
        candidates.sort { $0.error < $1.error }
        var best: (shift: Int, score: Double)?
        var runnerUp = Double.infinity
        for candidate in candidates.prefix(16) {
            let shift = candidate.shift, count = end - start - shift
            let score = meanAbsoluteDiff(a: a, aStartRow: start + shift, b: b, bStartRow: start, rowCount: count)
            guard score < min(7.5, baseline * 0.55) else { continue }
            let cost = score + candidate.error
            if cost < (best?.score ?? .infinity) {
                runnerUp = best?.score ?? .infinity
                best = (shift, cost)
            } else {
                runnerUp = min(runnerUp, cost)
            }
        }
        guard let best, runnerUp > best.score * 1.1 + 0.05 else { return nil }
        return best.shift
    }

    /// 将图像水平降采样到最多 96 列灰度图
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
