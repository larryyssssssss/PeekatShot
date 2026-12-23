import Foundation
import CoreGraphics

/// 智能 OCR 段落重排引擎：
/// 依据 Vision OCR 文字块的几何位置（行距、右边界、缩进、列表项与标点），
/// 自动合并因排版列宽导致的「视觉假换行」，保留真正的段落与列表换行，并修复英文行尾连字符断词
public enum OCRTextReflow {
    public struct ReflowResult: Equatable, Sendable {
        public let text: String
        public let paragraphCount: Int
    }

    public static func reflow(_ boxes: [OCRTextBox]) -> ReflowResult {
        let valid = boxes.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !valid.isEmpty else { return ReflowResult(text: "", paragraphCount: 0) }

        // 1. 先把同一视觉行内的碎片文字块合并成完整视觉行
        let sortedByY = valid.sorted { lhs, rhs in
            let tol = max(min(lhs.normalizedRect.height, rhs.normalizedRect.height) * 0.55, 0.012)
            if abs(lhs.normalizedRect.midY - rhs.normalizedRect.midY) <= tol {
                return lhs.normalizedRect.minX < rhs.normalizedRect.minX
            }
            return lhs.normalizedRect.midY < rhs.normalizedRect.midY
        }

        var visualLines: [(text: String, rect: CGRect)] = []
        for box in sortedByY {
            let clean = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if var last = visualLines.last {
                let tol = max(min(last.rect.height, box.normalizedRect.height) * 0.55, 0.012)
                if abs(box.normalizedRect.midY - last.rect.midY) <= tol {
                    last.text = smartJoin(last.text, clean)
                    last.rect = last.rect.union(box.normalizedRect)
                    visualLines[visualLines.count - 1] = last
                    continue
                }
            }
            visualLines.append((clean, box.normalizedRect))
        }

        guard visualLines.count > 1 else {
            return ReflowResult(text: visualLines[0].text, paragraphCount: 1)
        }

        // 估算正常行高与整段最大右边界
        let avgHeight = visualLines.map(\.rect.height).reduce(0, +) / CGFloat(visualLines.count)
        let maxRightX = visualLines.map(\.rect.maxX).max() ?? 1.0

        // 2. 逐行判断：该合并成同一句，还是应该真正换行分段
        var paragraphs: [String] = [visualLines[0].text]
        var prevRect = visualLines[0].rect

        for i in 1..<visualLines.count {
            let curr = visualLines[i]
            let prevText = paragraphs[paragraphs.count - 1]
            let gap = curr.rect.minY - prevRect.maxY

            let shouldBreak: Bool = {
                // (a) 纵向间距明显大于普通行距 → 新段落
                if gap > max(avgHeight * 0.78, 0.022) {
                    return true
                }
                // (b) 当前行以明显列表符号/编号开头 → 新段落
                if startsWithListMarker(curr.text) {
                    return true
                }
                // (c) 上一行以句末/冒号标点结尾，且明显未延伸到右边界（说明是主动结束的句子/标题）
                if endsWithStrongPunctuation(prevText) && prevRect.maxX < (maxRightX - 0.11) {
                    return true
                }
                // (d) 上一行非常短（如标题行，宽度不到全宽的 45%）且不以连接词/逗号结尾
                if prevRect.width < (maxRightX * 0.45) && !endsWithContinuationPunctuation(prevText) {
                    return true
                }
                return false
            }()

            if shouldBreak {
                paragraphs.append(curr.text)
            } else {
                paragraphs[paragraphs.count - 1] = smartJoin(prevText, curr.text)
            }
            prevRect = curr.rect
        }

        return ReflowResult(
            text: paragraphs.joined(separator: "\n"),
            paragraphCount: paragraphs.count
        )
    }

    /// 智能拼接两段同句文字：中文间无空格、英文间补空格、行尾英文连字符自动愈合
    private static func smartJoin(_ lhs: String, _ rhs: String) -> String {
        guard !lhs.isEmpty else { return rhs }
        guard !rhs.isEmpty else { return lhs }

        // 行尾英文断词连字符（如 "trans-" + "lation" -> "translation"）
        if lhs.hasSuffix("-"),
           let secondLast = lhs.dropLast().last, secondLast.isASCII && secondLast.isLetter,
           let firstNext = rhs.first, firstNext.isASCII && firstNext.isLowercase {
            return String(lhs.dropLast()) + rhs
        }

        let lastScalar = lhs.unicodeScalars.last!
        let firstScalar = rhs.unicodeScalars.first!
        if isCJK(lastScalar) && isCJK(firstScalar) {
            return lhs + rhs
        }
        return lhs + " " + rhs
    }

    private static func isCJK(_ s: UnicodeScalar) -> Bool {
        let v = s.value
        return (0x4E00...0x9FFF).contains(v)
            || (0x3400...0x4DBF).contains(v)
            || (0x3000...0x303F).contains(v)
            || (0xFF00...0xFFEF).contains(v)
            || (0x3040...0x30FF).contains(v)
    }

    private static func endsWithStrongPunctuation(_ s: String) -> Bool {
        guard let last = s.last else { return false }
        return "。！？.!?：:；;".contains(last)
    }

    private static func endsWithContinuationPunctuation(_ s: String) -> Bool {
        guard let last = s.last else { return false }
        return "，,、-—/(".contains(last)
    }

    private static func startsWithListMarker(_ s: String) -> Bool {
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        let prefixes = ["•", "·", "- ", "* ", "— ", "▪", "◦", "①", "②", "③", "④", "⑤", "⑥", "⑦", "⑧", "⑨", "# "]
        if prefixes.contains(where: { trimmed.hasPrefix($0) }) {
            return true
        }
        // 形如 "1. "、"2、"、"(1)"、"Q1 "
        if let regex = try? NSRegularExpression(pattern: #"^(?:\d+[.、\)]\s*|\(\d+\)\s*|Q\d+\s+)"#) {
            let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            return regex.firstMatch(in: trimmed, range: range) != nil
        }
        return false
    }
}
