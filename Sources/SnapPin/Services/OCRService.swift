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

    /// 返回带归一化左上角坐标（0...1）的文字块数组，供「贴图内直接划词」与「表格识别」使用
    static func recognizeTextBoxes(in cgImage: CGImage, accurate: Bool = true) async throws -> [OCRTextBox] {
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
                    let sorted = Self.sortObservations(request.results ?? [])
                    let boxes: [OCRTextBox] = sorted.compactMap { obs in
                        guard let str = obs.topCandidates(1).first?.string, !str.isEmpty else { return nil }
                        let vb = obs.boundingBox // Vision: bottom-left origin
                        let topLeftRect = CGRect(
                            x: vb.minX,
                            y: 1.0 - vb.maxY,
                            width: vb.width,
                            height: vb.height
                        )
                        return OCRTextBox(text: str, normalizedRect: topLeftRect)
                    }
                    continuation.resume(returning: boxes)
                } catch {
                    continuation.resume(throwing: OCRError.recognitionFailed(error.localizedDescription))
                }
            }
        }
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
