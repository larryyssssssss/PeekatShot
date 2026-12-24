import Foundation
import Vision
import CoreGraphics
import SnapPinCore

/// 基于 macOS 原生 Vision 框架的离线 OCR 文字识别服务（支持简体中文、繁体中文、英文）
enum OCRService {
    struct OCRResult: Sendable {
        let fullText: String
        let lineCount: Int
        let durationMs: Int
    }

    enum OCRError: LocalizedError {
        case recognitionFailed(String)

        var errorDescription: String? {
            switch self {
            case .recognitionFailed(let msg): return L10n.t("OCR failed. \(msg)", zh: "OCR 识别失败：\(msg)")
            }
        }
    }

    static func recognizeText(
        in cgImage: CGImage,
        accurate: Bool = true
    ) async throws -> OCRResult {
        let startTime = CFAbsoluteTimeGetCurrent()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = accurate ? .accurate : .fast
                request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
                request.usesLanguageCorrection = accurate
                request.automaticallyDetectsLanguage = true

                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    let observations = request.results ?? []
                    // Vision 坐标原点在左下角：按从上到下排序，同行按从左到右拼接
                    let sorted = Self.sortObservations(observations)
                    let lines = sorted.compactMap { $0.topCandidates(1).first?.string }
                    let text = lines.joined(separator: "\n")
                    let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - startTime) * 1000).rounded())
                    continuation.resume(returning: OCRResult(
                        fullText: text,
                        lineCount: lines.count,
                        durationMs: elapsedMs
                    ))
                } catch {
                    continuation.resume(throwing: OCRError.recognitionFailed(error.localizedDescription))
                }
            }
        }
    }

    private static func sortObservations(_ items: [VNRecognizedTextObservation]) -> [VNRecognizedTextObservation] {
        items.sorted { lhs, rhs in
            let yDiff = abs(lhs.boundingBox.midY - rhs.boundingBox.midY)
            let lineTolerance = min(lhs.boundingBox.height, rhs.boundingBox.height) * 0.55
            if yDiff <= max(lineTolerance, 0.012) {
                return lhs.boundingBox.minX < rhs.boundingBox.minX
            }
            return lhs.boundingBox.midY > rhs.boundingBox.midY
        }
    }

    /// 返回带归一化左上角坐标（0...1）的文字块数组。
    static func recognizeTextBoxes(in cgImage: CGImage, accurate: Bool = true) async throws -> [OCRTextBox] {
        try await recognizeRegions(in: cgImage, accurate: accurate) { observations in
            observations.compactMap { observation in
                guard let candidate = observation.topCandidates(1).first, !candidate.string.isEmpty else { return nil }
                return OCRTextBox(text: candidate.string, normalizedRect: topLeftRect(observation.boundingBox))
            }
        }
    }

    static func recognizeSelectionRegions(in cgImage: CGImage) async throws -> [PinTextRegion] {
        try await recognizeRegions(in: cgImage, accurate: true) { observations in
            observations.enumerated().flatMap { line, observation -> [PinTextRegion] in
                guard let candidate = observation.topCandidates(1).first, !candidate.string.isEmpty else { return [] }
                let text = candidate.string
                let ranges = text.ranges(of: #/\S+/#)
                var regions: [PinTextRegion] = []
                var end = text.startIndex
                var previousBox: CGRect?
                for range in ranges {
                    guard let box = try? candidate.boundingBox(for: range)?.boundingBox,
                          !box.isEmpty, previousBox.map({ box.midX > $0.midX }) ?? true else {
                        break
                    }
                    regions.append(PinTextRegion(text: String(text[range]), line: line,
                                                 separator: String(text[end..<range.lowerBound]),
                                                 normalizedRect: topLeftRect(box)))
                    previousBox = box
                    end = range.upperBound
                }
                if !regions.isEmpty, regions.count == ranges.count { return regions }
                return [PinTextRegion(text: text, line: line, separator: "",
                                      normalizedRect: topLeftRect(observation.boundingBox))]
            }
        }
    }

    private static func topLeftRect(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func recognizeRegions<Result: Sendable>(
        in cgImage: CGImage,
        accurate: Bool,
        map: @escaping @Sendable ([VNRecognizedTextObservation]) -> Result
    ) async throws -> Result {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = accurate ? .accurate : .fast
                request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
                request.usesLanguageCorrection = accurate
                request.automaticallyDetectsLanguage = true

                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    continuation.resume(returning: map(sortObservations(request.results ?? [])))
                } catch {
                    continuation.resume(throwing: OCRError.recognitionFailed(error.localizedDescription))
                }
            }
        }
    }

    static func annotationTextLineRects(in image: CGImage) async throws -> [CGRect] {
        // Fast Vision recognition can omit CJK rows or return only part of the line.
        let boxes = try await recognizeTextBoxes(in: image)
        try Task.checkCancellation()
        return await Task.detached(priority: .userInitiated) {
            let size = CGSize(width: image.width, height: image.height)
            let bounds = CGRect(origin: .zero, size: size)
            let scale = CGAffineTransform(scaleX: size.width, y: size.height)
            return boxes.map { box in
                let rect = box.normalizedRect.applying(scale).integral.intersection(bounds)
                guard rect.width >= 6, rect.height >= 8, let crop = image.cropping(to: rect),
                      let pixels = PixelBuffer(cgImage: crop),
                      let ink = textInkRows(in: pixels) else { return box.normalizedRect }
                return CGRect(x: box.normalizedRect.minX, y: (rect.minY + CGFloat(ink.lowerBound)) / size.height,
                              width: box.normalizedRect.width, height: CGFloat(ink.count) / size.height)
            }
        }.value
    }

    private static func textInkRows(in pixels: PixelBuffer) -> Range<Int>? {
        // Horizontal contrast isolates glyphs on light and dark backgrounds alike.
        let step = max(1, pixels.width / 320)
        let rows = (0..<pixels.height).map { y in
            var edges = 0
            var previous = pixels.colorAt(x: 0, y: y)
            for x in stride(from: step, to: pixels.width, by: step) {
                let color = pixels.colorAt(x: x, y: y)
                let contrast = max(abs(Int(color.r) - Int(previous.r)),
                                   abs(Int(color.g) - Int(previous.g)),
                                   abs(Int(color.b) - Int(previous.b)))
                if contrast >= 45 { edges += 1 }
                previous = color
            }
            return edges
        }

        let minimum = max(2, (rows.max() ?? 0) / 5)
        guard let top = rows.firstIndex(where: { $0 >= minimum }),
              let bottom = rows.lastIndex(where: { $0 >= minimum }),
              bottom - top + 1 >= pixels.height / 2 else { return nil }
        return top..<(bottom + 1)
    }

    /// 自动检测图片中的敏感信息（按用户已启用的隐私类别与自定义词过滤），返回精确子串的归一化左上角矩形
    static func detectSensitiveNormalizedRects(
        in cgImage: CGImage,
        enabledCategories: Set<SensitiveCategory> = SensitiveCategory.defaultEnabled,
        customKeywords: [String] = []
    ) async throws -> [(category: SensitiveCategory, normalizedRect: CGRect)] {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = ["zh-Hans", "en-US"]
                request.usesLanguageCorrection = false

                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    var hits: [(SensitiveCategory, CGRect)] = []
                    for obs in request.results ?? [] {
                        guard let candidate = obs.topCandidates(1).first else { continue }
                        let matches = SensitiveTextDetector.detectMatches(
                            in: candidate.string,
                            enabledCategories: enabledCategories,
                            customKeywords: customKeywords
                        )
                        for m in matches {
                            let vb: CGRect
                            if let subBox = try? candidate.boundingBox(for: m.range)?.boundingBox {
                                vb = subBox
                            } else {
                                vb = obs.boundingBox
                            }
                            // 严格贴合 Vision 识别的真实字高，不做纵向外扩，彻底避免遮挡上下行文字
                            let topLeftRect = CGRect(
                                x: max(vb.minX - 0.001, 0),
                                y: max(1.0 - vb.maxY, 0),
                                width: min(vb.width + 0.002, 1.0),
                                height: min(vb.height, 1.0)
                            )
                            hits.append((m.category, topLeftRect))
                        }
                    }
                    continuation.resume(returning: hits)
                } catch {
                    continuation.resume(throwing: OCRError.recognitionFailed(error.localizedDescription))
                }
            }
        }
    }
}
