import Foundation
import CoreGraphics

/// 滚动长截图核心拼接引擎（纯 Swift 像素行指纹 + SAD 精确重叠检测）
/// 自动忽略静态顶部/底部吸顶栏干扰，仅拼接向下滚动新增的像素行
public enum ImageStitcher {
    public struct StitchResult: Sendable {
        public let image: CGImage
        public let addedPixels: Int
        public let matchedOverlap: Int
    }

    /// 将新抓取的一帧垂直拼接到已有长图底部
    /// - Returns: 若检测到有效向下滚动新内容则返回拼接后的新图；若画面未变化或无法匹配则返回 nil
    public static func appendVertically(base: CGImage, nextFrame: CGImage) -> StitchResult? {
        guard base.width == nextFrame.width, base.width > 8, base.height > 16, nextFrame.height > 16 else {
            return nil
        }

        guard let baseRows = extractLumaRows(from: base),
              let nextRows = extractLumaRows(from: nextFrame)
        else { return nil }

        let baseH = baseRows.height
        let nextH = nextRows.height

        // 如果尾部几乎完全相同，说明用户还没继续滚动
        if nextH <= baseH && isRegionNearlyIdentical(
            a: baseRows, aStartRow: baseH - nextH,
            b: nextRows, bStartRow: 0,
            rowCount: nextH
        ) {
            return nil
        }

        // 避开可能存在的底部固定栏（最多跳过底部 8%），取一段高度为 stripH 的锚点条带
        let stripH = min(max(nextH / 7, 18), 48)
        let bottomMargin = min(max(nextH / 14, 4), 24)
        let anchorInBase = baseH - bottomMargin - stripH
        guard anchorInBase >= 0 else { return nil }

        // 在 nextFrame 中搜索与 anchorInBase 最匹配的起始行
        // 若画面向下滚动了 shift 像素，则原来在 base 底部的内容会出现在 nextFrame 更靠上的位置
        let maxSearchRow = nextH - bottomMargin - stripH - 4 // 至少向下滚动了 4 像素才拼接
        guard maxSearchRow >= 0 else { return nil }

        var bestRow = -1
        var bestScore = Double.greatestFiniteMagnitude

        // 粗搜步长 2，再精搜 ±3 像素，兼顾极速与精确
        for candidate in stride(from: 0, through: maxSearchRow, by: 2) {
            let score = meanAbsoluteDiff(
                a: baseRows, aStartRow: anchorInBase,
                b: nextRows, bStartRow: candidate,
                rowCount: stripH
            )
            if score < bestScore {
                bestScore = score
                bestRow = candidate
            }
        }

        if bestRow >= 0 {
            let refineLo = max(0, bestRow - 3)
            let refineHi = min(maxSearchRow, bestRow + 3)
            for candidate in refineLo...refineHi {
                let score = meanAbsoluteDiff(
                    a: baseRows, aStartRow: anchorInBase,
                    b: nextRows, bStartRow: candidate,
                    rowCount: stripH
                )
                if score < bestScore {
                    bestScore = score
                    bestRow = candidate
                }
            }
        }

        // 容忍轻微子像素抗锯齿误差（平均亮度差 < 7.5 / 255 视为可靠对齐）
        guard bestRow >= 0, bestScore < 7.5 else {
            return nil
        }

        // 计算新增内容起始行：base 在 anchorInBase + stripH 处截断，紧接 nextFrame 从 bestRow + stripH 到底部
        let keepBaseH = anchorInBase + stripH
        let nextAppendStart = bestRow + stripH
        let appendedH = nextH - nextAppendStart
        guard appendedH >= 4 else { return nil }

        let finalH = keepBaseH + appendedH
        // 保护上限（防止内存爆炸，约 24000px 高度足够超长页面）
        guard finalH <= 24000 else { return nil }

        guard let stitched = composeVertical(
            topImage: base,
            keepTopHeight: keepBaseH,
            bottomImage: nextFrame,
            bottomCropTopY: nextAppendStart,
            bottomCropHeight: appendedH
        ) else { return nil }

        return StitchResult(
            image: stitched,
            addedPixels: finalH - baseH,
            matchedOverlap: nextAppendStart
        )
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

    private static func isRegionNearlyIdentical(
        a: LumaGrid, aStartRow: Int,
        b: LumaGrid, bStartRow: Int,
        rowCount: Int
    ) -> Bool {
        let step = max(rowCount / 24, 1)
        var total = 0.0
        var samples = 0
        for r in stride(from: 0, to: rowCount, by: step) {
            total += meanAbsoluteDiff(a: a, aStartRow: aStartRow + r, b: b, bStartRow: bStartRow + r, rowCount: 1)
            samples += 1
        }
        return samples > 0 && (total / Double(samples)) < 1.2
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
