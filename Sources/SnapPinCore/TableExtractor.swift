import Foundation
import CoreGraphics

/// 单个 OCR 识别文字块（归一化坐标：左上角为 (0,0)，范围 0...1，便于做表格行列聚类）
public struct OCRTextBox: Equatable, Sendable {
    public let text: String
    public let normalizedRect: CGRect // top-left origin, 0..1

    public init(text: String, normalizedRect: CGRect) {
        self.text = text
        self.normalizedRect = normalizedRect
    }
}

/// 纯 Swift 表格行列空间聚类引擎：将 OCR 文字块还原为二维表格，导出 Markdown / Excel (TSV) / CSV
public enum TableExtractor {
    public struct ExtractedTable: Equatable, Sendable {
        public let rows: [[String]]

        public init(rows: [[String]]) {
            self.rows = rows
        }

        public var rowCount: Int { rows.count }
        public var columnCount: Int { rows.first?.count ?? 0 }

        /// Markdown 表格格式（直接粘贴进 Notion / Obsidian / GitHub / 飞书文档）
        public var markdown: String {
            guard !rows.isEmpty, columnCount > 0 else { return "" }
            var lines: [String] = []
            for (idx, row) in rows.enumerated() {
                let escaped = row.map { $0.replacingOccurrences(of: "|", with: "\\|") }
                lines.append("| " + escaped.joined(separator: " | ") + " |")
                if idx == 0 {
                    lines.append("| " + Array(repeating: "---", count: columnCount).joined(separator: " | ") + " |")
                }
            }
            return lines.joined(separator: "\n")
        }

        /// 制表符分隔格式（直接粘贴进 Excel / Numbers / 飞书表格自动分列）
        public var tsv: String {
            rows.map { row in
                row.map { $0.replacingOccurrences(of: "\t", with: " ") }.joined(separator: "\t")
            }.joined(separator: "\n")
        }

        /// 标准 CSV 格式
        public var csv: String {
            rows.map { row in
                row.map { cell -> String in
                    if cell.contains(",") || cell.contains("\"") || cell.contains("\n") {
                        return "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                    }
                    return cell
                }.joined(separator: ",")
            }.joined(separator: "\n")
        }
    }

    public static func extract(from boxes: [OCRTextBox]) -> ExtractedTable {
        let valid = boxes.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !valid.isEmpty else { return ExtractedTable(rows: []) }

        // 1. 按纵坐标 midY 聚类成行
        let sortedByY = valid.sorted { $0.normalizedRect.midY < $1.normalizedRect.midY }
        var rowGroups: [[OCRTextBox]] = []

        for box in sortedByY {
            if var lastRow = rowGroups.last {
                let rowMidY = lastRow.map(\.normalizedRect.midY).reduce(0, +) / CGFloat(lastRow.count)
                let avgH = lastRow.map(\.normalizedRect.height).reduce(0, +) / CGFloat(lastRow.count)
                let tolerance = max(avgH * 0.65, 0.014)
                if abs(box.normalizedRect.midY - rowMidY) <= tolerance {
                    lastRow.append(box)
                    rowGroups[rowGroups.count - 1] = lastRow
                    continue
                }
            }
            rowGroups.append([box])
        }

        // 每行内部按 X 从左到右排序
        rowGroups = rowGroups.map { row in
            row.sorted { $0.normalizedRect.minX < $1.normalizedRect.minX }
        }

        // 2. 通过水平投影区间合并发现全局列锚点
        let allByX = valid.sorted { $0.normalizedRect.minX < $1.normalizedRect.minX }
        var columnRanges: [(minX: CGFloat, maxX: CGFloat)] = []

        for box in allByX {
            let bMin = box.normalizedRect.minX
            let bMax = box.normalizedRect.maxX
            let bW = max(bMax - bMin, 0.005)

            // 寻找水平重叠度最高的既有列
            var bestIdx: Int?
            var bestOverlap: CGFloat = 0
            for (idx, col) in columnRanges.enumerated() {
                let overlap = min(col.maxX, bMax) - max(col.minX, bMin)
                let colW = max(col.maxX - col.minX, 0.005)
                let ratio = overlap / min(bW, colW)
                if overlap > 0 && ratio >= 0.25 && overlap > bestOverlap {
                    bestOverlap = overlap
                    bestIdx = idx
                }
            }

            if let idx = bestIdx {
                columnRanges[idx].minX = min(columnRanges[idx].minX, bMin)
                columnRanges[idx].maxX = max(columnRanges[idx].maxX, bMax)
            } else {
                columnRanges.append((bMin, bMax))
            }
        }

        columnRanges.sort { $0.minX < $1.minX }
        let colCount = max(columnRanges.count, 1)

        // 3. 将每个文字块填入最匹配的列单元格（同一单元格多块用空格连接）
        var matrix: [[String]] = []
        for row in rowGroups {
            var cells = Array(repeating: "", count: colCount)
            for box in row {
                let midX = box.normalizedRect.midX
                var bestCol = 0
                var bestDist = CGFloat.greatestFiniteMagnitude
                for (cIdx, col) in columnRanges.enumerated() {
                    if midX >= col.minX && midX <= col.maxX {
                        bestCol = cIdx
                        bestDist = 0
                        break
                    }
                    let dist = min(abs(midX - col.minX), abs(midX - col.maxX))
                    if dist < bestDist {
                        bestDist = dist
                        bestCol = cIdx
                    }
                }
                let text = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if cells[bestCol].isEmpty {
                    cells[bestCol] = text
                } else {
                    cells[bestCol] += " " + text
                }
            }
            matrix.append(cells)
        }

        return ExtractedTable(rows: matrix)
    }
}
