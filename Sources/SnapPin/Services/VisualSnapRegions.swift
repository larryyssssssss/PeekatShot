import CoreGraphics
import Vision

/// Regions in the frozen window, expressed in local points with a top-left origin.
enum VisualSnapRegions {
    static func detect(in image: CGImage, size: CGSize) -> [CGRect] {
        let rectangles = VNDetectRectanglesRequest()
        rectangles.minimumAspectRatio = 0.14
        rectangles.minimumSize = 0.08
        rectangles.minimumConfidence = 0.55
        rectangles.maximumObservations = 24
        rectangles.quadratureTolerance = 13

        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.recognitionLanguages = ["zh-Hans", "en-US"]
        text.usesLanguageCorrection = false
        guard (try? VNImageRequestHandler(cgImage: image).perform([rectangles, text])) != nil else { return [] }
        func local(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX * size.width, y: (1 - rect.maxY) * size.height,
                   width: rect.width * size.width, height: rect.height * size.height)
        }
        let visionOutlines = (rectangles.results ?? []).map { local($0.boundingBox) }
        let faintOutlines = softOutlines(in: image, size: size).filter { rect in
            !visionOutlines.contains { outline in
                let overlap = rect.intersection(outline)
                return !overlap.isNull && outline.height >= 56 && outline.width >= rect.width * 0.72 &&
                    overlap.width >= min(rect.width, outline.width) * 0.8 &&
                    overlap.height >= max(15, min(rect.height, outline.height) * 0.12)
            }
        }
        let outlines = visionOutlines + faintOutlines
        return blocks(in: size, outlines: outlines,
                      textLines: (text.results ?? []).map { local($0.boundingBox) })
    }

    private struct HorizontalEdge {
        let y: Int
        let left: Int
        let right: Int
    }

    /// Detect faint one-point card borders that the rectangle detector can miss.
    private static func softOutlines(in image: CGImage, size: CGSize) -> [CGRect] {
        let scale = min(1, 1500 / max(size.width, size.height))
        let width = Int(size.width * scale), height = Int(size.height * scale)
        guard width >= 160, height >= 150 else { return [] }
        var gray = [UInt8](repeating: 0, count: width * height)
        let rendered = gray.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { return [] }
        var edges: [HorizontalEdge] = []
        let minimumWidth = max(110, Int(155 * scale))
        func addEdge(y: Int, left: Int, right: Int) {
            guard right - left >= minimumWidth,
                  !edges.suffix(6).contains(where: {
                      y - $0.y <= 2 && abs($0.left - left) <= 10 && abs($0.right - right) <= 10
                  }) else { return }
            edges.append(HorizontalEdge(y: y, left: left, right: right))
        }
        for y in 2..<(height - 2) {
            var start = -1, last = -1
            for x in 2..<(width - 2) {
                let i = y * width + x
                let bright = Int(gray[i])
                let contrast = max(abs(bright - Int(gray[i - width])), abs(bright - Int(gray[i + width])))
                if contrast >= 5 {
                    if start < 0 { start = x }
                    last = x
                } else if start >= 0 && x - last > 3 {
                    addEdge(y: y, left: start, right: last)
                    start = -1
                }
            }
            if start >= 0 { addEdge(y: y, left: start, right: last) }
        }
        guard edges.count <= 220 else { return [] }

        func side(near edge: Int, top: Int, bottom: Int) -> Int? {
            let radius = max(12, Int(26 * scale))
            let first = max(2, edge - radius), last = min(width - 3, edge + radius)
            let rows = Array(stride(from: top + 12, to: bottom - 12, by: 4))
            guard first <= last, !rows.isEmpty else { return nil }
            var best = (x: edge, score: 0)
            for x in first...last {
                let score = rows.reduce(into: 0) { count, y in
                    let i = y * width + x
                    let center = Int(gray[i])
                    if max(abs(center - Int(gray[i - 1])), abs(center - Int(gray[i + 1]))) >= 5 { count += 1 }
                }
                if score > best.score { best = (x, score) }
            }
            return best.score * 5 >= rows.count * 3 ? best.x : nil
        }

        func extendSidePair(left: Int, right: Int, from bottom: Int, after top: Int) -> Int {
            let lastRow = min(height - 3, top + Int(Double(height) * 0.63))
            guard bottom < lastRow else { return bottom }
            func hasEdge(at x: Int, row: Int) -> Bool {
                ((x - 1)...(x + 1)).contains { column in
                    let i = row * width + column
                    let center = Int(gray[i])
                    return max(abs(center - Int(gray[i - 1])), abs(center - Int(gray[i + 1]))) >= 5
                }
            }
            var lastMatch = bottom
            for y in (bottom + 1)...lastRow {
                if hasEdge(at: left, row: y) && hasEdge(at: right, row: y) {
                    lastMatch = y
                } else if y - lastMatch > 12 {
                    break
                }
            }
            guard lastMatch - bottom > 14 else { return bottom }
            return edges.first(where: {
                $0.y >= lastMatch && $0.y <= lastMatch + 15 &&
                    abs($0.left - left) <= 33 && abs($0.right - right) <= 33
            })?.y ?? lastMatch
        }

        var outlines: [CGRect] = []
        for (index, top) in edges.enumerated() {
            for bottom in edges.dropFirst(index + 1) {
                let span = bottom.y - top.y
                if span > Int(Double(height) * 0.63) { break }
                guard span >= max(45, Int(56 * scale)),
                      abs(top.left - bottom.left) <= Int(35 * scale),
                      abs(top.right - bottom.right) <= Int(35 * scale),
                      let left = side(near: min(top.left, bottom.left), top: top.y, bottom: bottom.y),
                      let right = side(near: max(top.right, bottom.right), top: top.y, bottom: bottom.y)
                else { continue }
                let end = extendSidePair(left: left, right: right, from: bottom.y, after: top.y)
                outlines.append(CGRect(x: CGFloat(left) / scale, y: CGFloat(top.y) / scale,
                                       width: CGFloat(right - left + 1) / scale, height: CGFloat(end - top.y + 1) / scale))
            }
        }
        return outlines
    }

    static func blocks(in size: CGSize, outlines: [CGRect], textLines: [CGRect]) -> [CGRect] {
        let bounds = CGRect(origin: .zero, size: size)
        guard size.width >= 250, size.height >= 200 else { return [] }
        let lines = textLines.filter { $0.width >= 30 && $0.height >= 8 && $0.height <= 48 }
        var cards: [CGRect] = []
        let candidateCards = outlines.filter { rect in
            guard rect.width >= 160, rect.height >= 56, rect.height <= size.height * 0.63 else { return false }
            let contained = lines.filter { rect.contains($0.center) }.sorted { $0.midY < $1.midY }
            guard let first = contained.first, let last = contained.last,
                  last.midY - first.midY >= 19,
                  first.minY - rect.minY <= 52, rect.maxY - last.maxY <= 52 else { return false }
            // A large loose outline can enclose both a response and its following card.
            return zip(contained, contained.dropFirst()).allSatisfy { pair in
                pair.1.minY - pair.0.maxY <= max(34, min(pair.0.height, pair.1.height) * 2.2)
            }
        }.sorted { $0.area > $1.area }

        for rect in candidateCards {
            guard !cards.contains(where: { $0.intersection(rect).area >= rect.area * 0.82 }) else { continue }
            cards.append(rect.intersection(bounds))
        }

        // Keep standalone body text together across short paragraph breaks. Small labels
        // and lines inside cards cannot seed another automatic target.
        let body = lines.filter { line in
            line.width >= 115 && !cards.contains(where: { $0.contains(line.center) })
        }.sorted { $0.midY < $1.midY }
        var runs: [[CGRect]] = []
        for (lineIndex, line) in body.enumerated() {
            if lineIndex + 1 < body.count {
                let next = body[lineIndex + 1]
                if abs(line.minX - next.minX) <= 24, line.width < next.width * 0.32,
                   (16...34).contains(next.minY - line.maxY),
                   runs.last?.last.map({ line.minY - $0.maxY > 24 }) ?? true {
                    continue
                }
            }
            if let index = runs.lastIndex(where: { run in
                guard let last = run.last, let first = run.first,
                      line.minY - last.maxY <= max(34, min(line.height, last.height) * 2.25),
                      line.midY - last.midY <= 66 else { return false }
                let overlap = min(line.maxX, last.maxX) - max(line.minX, last.minX)
                guard abs(line.minX - first.minX) <= 44 || overlap >= min(line.width, last.width) * 0.65 else {
                    return false
                }
                let between = CGRect(x: min(line.minX, last.minX), y: last.midY,
                                     width: max(line.maxX, last.maxX) - min(line.minX, last.minX),
                                     height: max(1, line.midY - last.midY))
                return !cards.contains(where: { $0.intersection(between).area > between.area * 0.25 })
            }) {
                runs[index].append(line)
            } else {
                runs.append([line])
            }
        }

        var blocks = cards
        for run in runs {
            guard let first = run.first, let last = run.last,
                  last.midY - first.midY >= 27 else { continue }
            let region = run.dropFirst().reduce(first) { $0.union($1) }.insetBy(dx: -8, dy: -8)
            if region.width >= 180 && region.height >= 56 {
                if let header = blocks.firstIndex(where: {
                    $0.height <= 96 && first.minX >= $0.minX - 8 && first.minX <= $0.minX + 62 &&
                        region.maxX <= $0.maxX + 8 && (0...18).contains(first.minY - $0.maxY)
                }) {
                    // Some file cards draw a border around the header but leave the attached rows open.
                    blocks[header] = blocks[header].union(region).intersection(bounds)
                } else {
                    blocks.append(region.intersection(bounds))
                }
            }
        }

        // Keep each reading column limited to a few substantial targets.
        var result: [CGRect] = []
        for region in blocks.sorted(by: { $0.area > $1.area }) {
            let sameColumn = result.filter {
                min($0.maxX, region.maxX) - max($0.minX, region.minX) >= min($0.width, region.width) * 0.6
            }
            if sameColumn.count < 4 { result.append(region) }
        }
        return result.sorted { $0.minY < $1.minY }
    }
}

private extension CGRect {
    var area: CGFloat { isNull || isEmpty ? 0 : width * height }
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
