import Foundation
import CoreGraphics
import SnapPinCore

/// 截屏内容类型智能判定引擎（区分「代码/TXT/MD 等纯文字截图」与「含图表/照片/UI 视觉元素截图」）：
/// - 对纯文字类截图自动提取高质量文本直发 AI，省流量、响应快 3 倍，且兼容纯文本模型
/// - 对包含视觉图形、图表、照片、设计稿或标注箭头的截图自动走原图多模态识图
enum ImageContentAnalyzer {
    struct AnalysisResult: Sendable {
        let isPureTextLikely: Bool
        let extractedText: String
        let charCount: Int
        let reason: String
    }

    static func analyze(cgImage: CGImage) async -> AnalysisResult {
        let boxes = (try? await OCRService.recognizeTextBoxes(in: cgImage, accurate: true)) ?? []
        let reflowed = OCRTextReflow.reflow(boxes)
        let text = reflowed.text.trimmingCharacters(in: .whitespacesAndNewlines)

        // 文字过少时（例如图标、纯图、极短按钮），一律按视觉图片发送
        guard text.count >= 16, !boxes.isEmpty else {
            return AnalysisResult(
                isPureTextLikely: false,
                extractedText: text,
                charCount: text.count,
                reason: L10n.t("Little text found. Using the image.", zh: "文字较少，优先以原图识图")
            )
        }

        let visualStats = await Task.detached(priority: .userInitiated) {
            Self.measureNonTextVisualComplexity(cgImage: cgImage, textBoxes: boxes)
        }.value

        // 代码编辑器 / 终端 / TXT / MD / 纯文本文章：文字框外背景高度均匀（低边缘密度 + 低彩色占比）
        let isPureText = visualStats.nonTextEdgeRatio < 0.068 && visualStats.nonTextRichColorRatio < 0.14
        let reason = isPureText
            ? L10n.t("Detected mostly text or code. Sending text only.", zh: "识别为纯文字/代码画面，已自动切换纯文字直发")
            : L10n.t("Detected visual content. Using the original image.", zh: "检测到图表/图片等视觉元素，已自动保持原图识图")

        return AnalysisResult(
            isPureTextLikely: isPureText,
            extractedText: text,
            charCount: text.count,
            reason: reason
        )
    }

    private struct VisualStats: Sendable {
        let nonTextEdgeRatio: Double
        let nonTextRichColorRatio: Double
    }

    private nonisolated static func measureNonTextVisualComplexity(
        cgImage: CGImage,
        textBoxes: [OCRTextBox]
    ) -> VisualStats {
        let gridW = 96
        let gridH = 96
        let bytesPerRow = gridW * 4
        var pixels = [UInt8](repeating: 0, count: gridW * gridH * 4)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: gridW,
            height: gridH,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return VisualStats(nonTextEdgeRatio: 1.0, nonTextRichColorRatio: 1.0)
        }

        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: gridW, height: gridH))

        // 构建文字框掩码（top-left 归一化坐标 → grid 像素坐标，外扩 2 格避免文字抗锯齿边缘干扰）
        var isTextPixel = [Bool](repeating: false, count: gridW * gridH)
        for box in textBoxes {
            let r = box.normalizedRect
            let x0 = max(Int(floor(r.minX * CGFloat(gridW))) - 2, 0)
            let x1 = min(Int(ceil(r.maxX * CGFloat(gridW))) + 2, gridW - 1)
            let y0 = max(Int(floor(r.minY * CGFloat(gridH))) - 2, 0)
            let y1 = min(Int(ceil(r.maxY * CGFloat(gridH))) + 2, gridH - 1)
            guard x0 <= x1, y0 <= y1 else { continue }
            for y in y0...y1 {
                let rowOff = y * gridW
                for x in x0...x1 {
                    isTextPixel[rowOff + x] = true
                }
            }
        }

        // 统计非文字区域的边缘跃迁密度与高饱和彩色占比
        var nonTextCount = 0
        var edgePairs = 0
        var strongEdges = 0
        var richColorPixels = 0

        for y in 0..<gridH {
            for x in 0..<gridW {
                let idx = y * gridW + x
                if isTextPixel[idx] { continue }
                nonTextCount += 1

                let p = idx * 4
                let r = Int(pixels[p])
                let g = Int(pixels[p + 1])
                let b = Int(pixels[p + 2])
                let maxC = max(r, max(g, b))
                let minC = min(r, min(g, b))
                if (maxC - minC) > 42 && maxC > 55 {
                    richColorPixels += 1
                }

                if x + 1 < gridW && !isTextPixel[idx + 1] {
                    let q = (idx + 1) * 4
                    let diff = abs(r - Int(pixels[q])) + abs(g - Int(pixels[q + 1])) + abs(b - Int(pixels[q + 2]))
                    edgePairs += 1
                    if diff > 75 { strongEdges += 1 }
                }
                if y + 1 < gridH && !isTextPixel[idx + gridW] {
                    let q = (idx + gridW) * 4
                    let diff = abs(r - Int(pixels[q])) + abs(g - Int(pixels[q + 1])) + abs(b - Int(pixels[q + 2]))
                    edgePairs += 1
                    if diff > 75 { strongEdges += 1 }
                }
            }
        }

        // 若整张图几乎全是密密麻麻的文字（非文字像素占比极低），直接判定为纯文字
        if nonTextCount < (gridW * gridH) / 12 {
            return VisualStats(nonTextEdgeRatio: 0.0, nonTextRichColorRatio: 0.0)
        }

        let edgeRatio = edgePairs > 0 ? Double(strongEdges) / Double(edgePairs) : 0.0
        let richRatio = Double(richColorPixels) / Double(max(nonTextCount, 1))
        return VisualStats(nonTextEdgeRatio: edgeRatio, nonTextRichColorRatio: richRatio)
    }
}
