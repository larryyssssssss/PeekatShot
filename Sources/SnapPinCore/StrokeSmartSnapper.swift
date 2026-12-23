import Foundation
import CoreGraphics

/// 智能笔迹拉直与文字行对齐引擎（对标 GoodNotes / Apple Markup）：
/// 1. 仅对「近似直线」意图生效（弦长/路径长 >= 0.90 且偏离度小），绝不干扰画圆、打勾、手写涂鸦
/// 2. 支持同一视觉行上的「多词/多框联合匹配」（例如 `1234 567 890` 被 OCR 拆成 3 个框时，标 `1234 567` 会精准覆盖前两框的联合范围，绝不会误缩成仅标 `1234`）
/// 3. 支持同色荧光笔重叠合并与首尾端直接拖拽微调（防止同色二次标记叠黑）
public enum StrokeSmartSnapper {
    public struct SnapOutcome: Equatable, Sendable {
        public let item: AnnotationItem
        public let didSnapToTextLine: Bool
        public let didStraighten: Bool
    }

    public struct HighlighterHit: Equatable, Sendable {
        public let id: UUID
        public let adjustLeftEnd: Bool
    }

    /// 尝试对刚画完的画笔/荧光笔笔迹做智能拉直与文字行对齐
    public static func snapIfAppropriate(
        _ item: AnnotationItem,
        textLineRects: [CGRect]
    ) -> SnapOutcome {
        guard item.tool == .pen || item.tool == .highlighter,
              item.points.count >= 3,
              let first = item.points.first,
              let last = item.points.last
        else {
            return SnapOutcome(item: item, didSnapToTextLine: false, didStraighten: false)
        }

        let chord = hypot(last.x - first.x, last.y - first.y)
        guard chord >= 26 else {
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
                candidates: textLineRects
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
                let finalY: CGFloat
                if item.tool == .highlighter {
                    finalY = targetBand.midY
                    let desiredHeight = min(max(targetBand.height * 1.15, 16), 44)
                    updated.lineWidth = desiredHeight / 4.5
                } else {
                    let relativeY = (avgY - targetBand.minY) / max(targetBand.height, 1)
                    if relativeY >= 0.68 {
                        finalY = targetBand.maxY + 1.5
                    } else {
                        finalY = targetBand.midY
                    }
                }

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
        } else {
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

    /// 查找点击位置命中的「同色水平荧光笔」标注，用于直接拖拽调整其左端或右端（加长/缩短，不二次叠黑）
    public static func hitTestSameColorHighlighter(
        at point: CGPoint,
        color: RGBAColor,
        items: [AnnotationItem]
    ) -> HighlighterHit? {
        for item in items.reversed() {
            guard item.tool == .highlighter,
                  item.color == color,
                  item.points.count == 2,
                  let p0 = item.points.first,
                  let p1 = item.points.last,
                  abs(p0.y - p1.y) <= 3.0
            else { continue }

            let minX = min(p0.x, p1.x)
            let maxX = max(p0.x, p1.x)
            let bandHalfH = max(item.lineWidth * 4.5, 16) * 0.55
            guard point.y >= p0.y - bandHalfH && point.y <= p0.y + bandHalfH,
                  point.x >= minX - 14 && point.x <= maxX + 14
            else { continue }

            let distLeft = abs(point.x - minX)
            let distRight = abs(point.x - maxX)
            return HighlighterHit(id: item.id, adjustLeftEnd: distLeft < distRight)
        }
        return nil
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
        candidates: [CGRect]
    ) -> RowMatch? {
        // 1. 找出与当前画笔处于同一水平行带的所有 OCR 框
        let rowBoxes = candidates
            .filter { rect in
                let verticalTol = max(rect.height * 0.48, 8)
                return avgY >= rect.minY - verticalTol && avgY <= rect.maxY + verticalTol
            }
            .sorted { $0.minX < $1.minX }

        guard !rowBoxes.isEmpty else { return nil }

        // 2. 找出该行中被用户画笔实际覆盖的每一个词/段框（避免只取最大单框导致 `1234 567` 漏掉 `567`）
        let coveredBoxes = rowBoxes.filter { rect in
            let overlap = min(maxX, rect.maxX) - max(minX, rect.minX)
            guard overlap > 0 else { return false }
            let boxCoverage = overlap / max(rect.width, 1)
            return overlap >= 10 || boxCoverage >= 0.30
        }

        guard !coveredBoxes.isEmpty else { return nil }

        let fullUnion = rowBoxes.dropFirst().reduce(rowBoxes[0]) { $0.union($1) }
        let coveredUnion = coveredBoxes.dropFirst().reduce(coveredBoxes[0]) { $0.union($1) }
        return RowMatch(
            rowBoxes: rowBoxes,
            coveredBoxes: coveredBoxes,
            fullRowUnion: fullUnion,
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
