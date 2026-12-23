import Foundation
import CoreGraphics

/// Matches deliberate text strokes in top-left canvas coordinates.
public enum StrokeSmartSnapper {
    public struct SnapOutcome: Equatable, Sendable {
        public let item: AnnotationItem
        public let didSnapToTextLine: Bool
        public let didStraighten: Bool
    }

    public static func snapHighlighter(_ item: AnnotationItem, textLineRects: [CGRect], heightScale: CGFloat = 1) -> [AnnotationItem] {
        let rows = textRows(from: textLineRects)
        if let items = multilineMarkers(for: item, rows: rows, heightScale: heightScale) {
            return items
        }
        return [snapIfAppropriate(item, rows: rows, heightScale: heightScale).item]
    }

    /// 尝试对刚画完的画笔/荧光笔笔迹做智能拉直与文字行对齐
    public static func snapIfAppropriate(
        _ item: AnnotationItem,
        textLineRects: [CGRect]
    ) -> SnapOutcome {
        snapIfAppropriate(item, rows: textRows(from: textLineRects))
    }

    private static func snapIfAppropriate(_ item: AnnotationItem, rows: [TextRow], heightScale: CGFloat = 1) -> SnapOutcome {
        if item.tool == .pen {
            guard let underline = snapUnderline(item, rows: rows) else {
                return SnapOutcome(item: item, didSnapToTextLine: false, didStraighten: false)
            }
            return SnapOutcome(item: underline, didSnapToTextLine: true, didStraighten: true)
        }

        guard item.tool == .highlighter,
              item.points.count >= 2,
              let first = item.points.first,
              let last = item.points.last
        else {
            return SnapOutcome(item: item, didSnapToTextLine: false, didStraighten: false)
        }

        let chord = hypot(last.x - first.x, last.y - first.y)
        guard chord >= 5 else {
            return SnapOutcome(item: item, didSnapToTextLine: false, didStraighten: false)
        }

        var pathLen: CGFloat = 0
        for i in 1..<item.points.count {
            pathLen += hypot(item.points[i].x - item.points[i - 1].x, item.points[i].y - item.points[i - 1].y)
        }
        guard pathLen > 0, (chord / pathLen) >= 0.90 else {
            return SnapOutcome(item: item, didSnapToTextLine: false, didStraighten: false)
        }

        let maxDev = maxPerpendicularDeviation(points: item.points, from: first, to: last)
        let allowedDev = max(16.0, chord * 0.085)
        guard maxDev <= allowedDev else {
            return SnapOutcome(item: item, didSnapToTextLine: false, didStraighten: false)
        }

        let dx = abs(last.x - first.x)
        let dy = abs(last.y - first.y)
        let angleDeg = atan2(min(dx, dy), max(dx, dy)) * 180.0 / .pi
        guard angleDeg <= 12.0 else {
            return SnapOutcome(item: item, didSnapToTextLine: false, didStraighten: false)
        }

        var updated = item
        let isHorizontal = dx >= dy

        if isHorizontal {
            let avgY = item.points.map(\.y).reduce(0, +) / CGFloat(item.points.count)
            let rawMinX = min(first.x, last.x)
            let rawMaxX = max(first.x, last.x)
            let strokeSpan = rawMaxX - rawMinX

            if let match = matchTextRow(
                avgY: avgY,
                minX: rawMinX,
                maxX: rawMaxX,
                rows: rows
            ) {
                let finalMinX: CGFloat
                let finalMaxX: CGFloat

                let fullRowOverlap = max(min(rawMaxX, match.fullRowUnion.maxX) - max(rawMinX, match.fullRowUnion.minX), 0)
                let fullRowCoverage = fullRowOverlap / max(match.fullRowUnion.width, 1)

                if fullRowCoverage >= 0.78 && match.coveredBoxes.count == match.rowBoxes.count {
                    // 整行标记意图：两端贴齐整行起止
                    finalMinX = match.fullRowUnion.minX
                    finalMaxX = match.fullRowUnion.maxX
                } else {
                    // 多词或局部精准标记：按首尾命中的文字框边缘轻吸附，绝不误把 `1234 567` 缩成 `1234`！
                    let firstBox = match.coveredBoxes.first!
                    let lastBox = match.coveredBoxes.last!

                    // 仅在距离首/尾词框边界 <= 14pt（紧贴词首/词尾）时轻吸附，严格保留宽行内的局部起止位置
                    let leftSnapThreshold = min(max(firstBox.width * 0.18, 6), 14)
                    if abs(rawMinX - firstBox.minX) <= leftSnapThreshold || rawMinX < firstBox.minX {
                        finalMinX = min(firstBox.minX, rawMinX + 6)
                    } else {
                        finalMinX = rawMinX
                    }

                    let rightSnapThreshold = min(max(lastBox.width * 0.18, 6), 14)
                    if abs(rawMaxX - lastBox.maxX) <= rightSnapThreshold || rawMaxX > lastBox.maxX {
                        finalMaxX = max(lastBox.maxX, rawMaxX - 6)
                    } else {
                        finalMaxX = rawMaxX
                    }
                }

                let targetBand = match.coveredUnion
                let height = fittedHeight(for: targetBand, heightScale: heightScale)
                updated.highlighterHeight = height
                updated.isTextHighlight = true
                let finalY = targetBand.maxY - height / 2

                let pStart = CGPoint(x: min(finalMinX, finalMaxX), y: finalY)
                let pEnd = CGPoint(x: max(finalMinX, finalMaxX), y: finalY)
                updated.startPoint = pStart
                updated.endPoint = pEnd
                updated.points = [pStart, pEnd]
                return SnapOutcome(item: updated, didSnapToTextLine: true, didStraighten: true)
            }

            if strokeSpan >= 26 {
                let pStart = CGPoint(x: rawMinX, y: avgY)
                let pEnd = CGPoint(x: rawMaxX, y: avgY)
                updated.startPoint = pStart
                updated.endPoint = pEnd
                updated.points = [pStart, pEnd]
                return SnapOutcome(item: updated, didSnapToTextLine: false, didStraighten: true)
            }
        } else if chord >= 26 {
            let avgX = item.points.map(\.x).reduce(0, +) / CGFloat(item.points.count)
            let pStart = CGPoint(x: avgX, y: min(first.y, last.y))
            let pEnd = CGPoint(x: avgX, y: max(first.y, last.y))
            updated.startPoint = pStart
            updated.endPoint = pEnd
            updated.points = [pStart, pEnd]
            return SnapOutcome(item: updated, didSnapToTextLine: false, didStraighten: true)
        }

        return SnapOutcome(item: item, didSnapToTextLine: false, didStraighten: false)
    }

    private static func snapUnderline(_ item: AnnotationItem, rows: [TextRow]) -> AnnotationItem? {
        guard let first = item.points.first, let last = item.points.last else { return nil }
        let left = min(first.x, last.x)
        let right = max(first.x, last.x)
        let span = right - left
        guard span >= 8, abs(last.y - first.y) <= max(2, span * 0.14) else { return nil }

        let steps = zip(item.points, item.points.dropFirst())
        let xTravel = steps.reduce(CGFloat.zero) { $0 + abs($1.1.x - $1.0.x) }
        let yTravel = steps.reduce(CGFloat.zero) { $0 + abs($1.1.y - $1.0.y) }
        guard xTravel <= span * 1.08, yTravel <= max(3, span * 0.32) else { return nil }

        let minY = item.points.map(\.y).min() ?? first.y
        let maxY = item.points.map(\.y).max() ?? last.y
        let midY = (minY + maxY) / 2
        let horizontalMatch = rows.map(\.rect).filter { row in
            min(right, row.maxX) - max(left, row.minX) >= span * 0.68
        }
        let target = horizontalMatch.filter { row in
            let startsBelow = minY >= row.maxY - max(1, item.lineWidth / 2)
            let bottomAllowance = max(8, row.height * (startsBelow ? 1.05 : 0.50), item.lineWidth * 3)
            let jitter = max(2, row.height * (startsBelow ? 0.70 : 0.30))
            return span >= row.height * 0.55 &&
                maxY - minY <= jitter &&
                maxPerpendicularDeviation(points: item.points, from: first, to: last) <= jitter &&
                minY >= row.minY + row.height * 0.25 &&
                maxY <= row.maxY + bottomAllowance
        }.min { abs($0.maxY - midY) < abs($1.maxY - midY) }
        guard let row = target else { return nil }

        let gap = max(1, row.height * 0.07)
        let underlineY = row.maxY + gap + item.lineWidth / 2
        guard !horizontalMatch.contains(where: {
            $0.minY > row.minY && $0.minY < underlineY + item.lineWidth / 2 && $0.maxY > row.maxY
        }) else { return nil }

        var underline = item
        underline.startPoint = CGPoint(x: first.x, y: underlineY)
        underline.endPoint = CGPoint(x: last.x, y: underlineY)
        underline.points = [underline.startPoint, underline.endPoint]
        return underline
    }

    private struct TextRow {
        var boxes: [CGRect]
        var rect: CGRect
    }

    private static func textRows(from candidates: [CGRect]) -> [TextRow] {
        var lines: [TextRow] = []
        for box in candidates.filter({ !$0.isEmpty }).sorted(by: { $0.midY < $1.midY }) {
            if let index = lines.lastIndex(where: {
                abs($0.rect.midY - box.midY) <= max(2, min($0.rect.height, box.height) * 0.45)
            }) {
                lines[index].boxes.append(box)
                lines[index].rect = lines[index].rect.union(box)
            } else {
                lines.append(TextRow(boxes: [box], rect: box))
            }
        }

        // A large horizontal gap separates columns even if their baselines align.
        var rows: [TextRow] = []
        for line in lines {
            var segment: TextRow?
            for box in line.boxes.sorted(by: { $0.minX < $1.minX }) {
                if var existing = segment, box.minX - existing.rect.maxX <= max(60, line.rect.height * 3) {
                    existing.boxes.append(box)
                    existing.rect = existing.rect.union(box)
                    segment = existing
                } else {
                    if let segment { rows.append(segment) }
                    segment = TextRow(boxes: [box], rect: box)
                }
            }
            if let segment { rows.append(segment) }
        }
        return rows
    }

    private static func fittedHeight(for band: CGRect, heightScale: CGFloat) -> CGFloat {
        // Default coverage starts one quarter down the text. Width presets grow upward from the same bottom edge.
        min(band.height * 0.75 * heightScale, band.height)
    }

    private static func multilineMarkers(for item: AnnotationItem, rows: [TextRow], heightScale: CGFloat) -> [AnnotationItem]? {
        guard item.tool == .highlighter, item.points.count >= 3,
              let first = item.points.first, let last = item.points.last else { return nil }
        let top = first.y <= last.y ? first : last
        let bottom = first.y <= last.y ? last : first
        let verticalTravel = zip(item.points, item.points.dropFirst()).reduce(CGFloat.zero) {
            $0 + abs($1.0.y - $1.1.y)
        }
        guard bottom.y - top.y >= 10, bottom.y - top.y >= verticalTravel * 0.75 else { return nil }

        func closestRow(to point: CGPoint) -> CGRect? {
            rows.map(\.rect).filter {
                $0.insetBy(dx: -12, dy: -max(4, $0.height * 0.3)).contains(point)
            }.min { abs($0.midY - point.y) < abs($1.midY - point.y) }
        }
        guard let start = closestRow(to: top), let end = closestRow(to: bottom),
              end.midY - start.midY > max(4, min(start.height, end.height) * 0.45) else { return nil }
        let commonLeft = max(start.minX, end.minX)
        let commonRight = min(start.maxX, end.maxX)
        guard commonRight - commonLeft >= min(start.width, end.width) * 0.25 else { return nil }
        let middle = rows.map(\.rect).filter {
            $0.midY > start.midY && $0.midY < end.midY &&
                min($0.maxX, commonRight) - max($0.minX, commonLeft) >= min($0.width, commonRight - commonLeft) * 0.5
        }.sorted { $0.midY < $1.midY }
        let bands = [start] + middle + [end]
        guard zip(bands, bands.dropFirst()).allSatisfy({ pair in
            pair.1.midY - pair.0.midY <= max(32, max(pair.0.height, pair.1.height) * 2.5)
        }) else {
            return nil
        }

        return bands.enumerated().compactMap { index, row in
            let left = index == 0 ? min(max(top.x, row.minX), row.maxX) : row.minX
            let right = index == bands.count - 1 ? max(min(bottom.x, row.maxX), row.minX) : row.maxX
            guard right - left >= 2 else { return nil }
            let height = fittedHeight(for: row, heightScale: heightScale)
            var mark = AnnotationItem(tool: .highlighter, color: item.color, lineWidth: item.lineWidth)
            mark.isTextHighlight = true
            mark.setHorizontalMarker(CGRect(x: left, y: row.maxY - height, width: right - left, height: height))
            return mark
        }
    }

    private struct RowMatch {
        let rowBoxes: [CGRect]
        let coveredBoxes: [CGRect]
        let fullRowUnion: CGRect
        let coveredUnion: CGRect
    }

    private static func matchTextRow(
        avgY: CGFloat,
        minX: CGFloat,
        maxX: CGFloat,
        rows: [TextRow]
    ) -> RowMatch? {
        guard let row = rows.filter({
            let rect = $0.rect
            let tolerance = max(rect.height * 0.48, 8)
            return avgY >= rect.minY - tolerance && avgY <= rect.maxY + tolerance &&
                min(maxX, rect.maxX) > max(minX, rect.minX)
        }).min(by: { abs($0.rect.midY - avgY) < abs($1.rect.midY - avgY) }) else { return nil }
        let rowBoxes = row.boxes

        // 2. 找出该行中被用户画笔实际覆盖的每一个词/段框（避免只取最大单框导致 `1234 567` 漏掉 `567`）
        let coveredBoxes = rowBoxes.filter { rect in
            let overlap = min(maxX, rect.maxX) - max(minX, rect.minX)
            guard overlap > 0 else { return false }
            let boxCoverage = overlap / max(rect.width, 1)
            return overlap >= 5 || boxCoverage >= 0.30
        }

        guard !coveredBoxes.isEmpty else { return nil }

        let coveredUnion = coveredBoxes.dropFirst().reduce(coveredBoxes[0]) { $0.union($1) }
        return RowMatch(
            rowBoxes: rowBoxes,
            coveredBoxes: coveredBoxes,
            fullRowUnion: row.rect,
            coveredUnion: coveredUnion
        )
    }

    private static func maxPerpendicularDeviation(points: [CGPoint], from a: CGPoint, to b: CGPoint) -> CGFloat {
        let vx = b.x - a.x
        let vy = b.y - a.y
        let len = hypot(vx, vy)
        guard len > 0.001 else { return 0 }
        var maxDist: CGFloat = 0
        for p in points {
            let area2 = abs(vx * (p.y - a.y) - vy * (p.x - a.x))
            let dist = area2 / len
            if dist > maxDist { maxDist = dist }
        }
        return maxDist
    }
}
