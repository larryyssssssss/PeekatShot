import CoreGraphics

/// Find filled cards in the frozen capture without waiting for AX or text recognition.
/// The result uses top-left display points, like the capture canvas.
enum ColorBlockDetector {
    static func detect(in image: CGImage, size: CGSize) -> [CGRect] {
        guard size.width >= 140, size.height >= 40 else { return [] }
        let scale = min(1, 2048 / max(size.width, size.height))
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        guard width >= 80, height >= 24 else { return [] }
        var pixels = [UInt32](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return [] }

        // Scan contiguous runs. Compare to a fixed seed so a gentle gradient cannot
        // bridge two fills. Text and icons are holes inside the connected background.
        var seen = [Bool](repeating: false, count: pixels.count)
        var pending = [Int]()
        var result = [CGRect]()
        let step = max(4, Int(8 * scale))
        let sx = size.width / CGFloat(width), sy = size.height / CGFloat(height)
        for y in stride(from: step / 2, to: height, by: step) {
            for x in stride(from: step / 2, to: width, by: step) {
                let seed = y * width + x
                if seen[seed] { continue }
                let color = pixels[seed]
                func matches(_ i: Int, tolerance: Int = 2) -> Bool {
                    let value = pixels[i]
                    return color == value || (abs(Int(color & 255) - Int(value & 255)) <= tolerance &&
                        abs(Int((color >> 8) & 255) - Int((value >> 8) & 255)) <= tolerance &&
                        abs(Int((color >> 16) & 255) - Int((value >> 16) & 255)) <= tolerance)
                }
                var left = x, right = x, top = y, bottom = y, count = 0
                pending.append(seed)
                while let i = pending.popLast() {
                    if seen[i] { continue }
                    let row = i / width, start = row * width
                    var a = i, b = i
                    while a > start && !seen[a - 1] && matches(a - 1) { a -= 1 }
                    while b < start + width - 1 && !seen[b + 1] && matches(b + 1) { b += 1 }
                    left = min(left, a - start)
                    right = max(right, b - start)
                    top = min(top, row)
                    bottom = max(bottom, row)
                    count += b - a + 1
                    var above = false, below = false
                    for j in a...b {
                        seen[j] = true
                        let up = row > 0 && !seen[j - width] && matches(j - width)
                        let down = row + 1 < height && !seen[j + width] && matches(j + width)
                        if up && !above { pending.append(j - width) }
                        if down && !below { pending.append(j + width) }
                        above = up
                        below = down
                    }
                }
                let w = right - left + 1, h = bottom - top + 1
                guard CGFloat(w) * sx >= 140, CGFloat(h) * sy >= 40,
                      w * h * 3 <= width * height * 2, count * 2 >= w * h,
                      [left == 0, top == 0, right == width - 1, bottom == height - 1].filter({ $0 }).count <= 1
                else { continue }
                // Rounded corners shorten the straight side of a shallow message bubble.
                func edge(_ start: Int, _ stride: Int, _ length: Int, _ outward: Int) -> Bool {
                    var run = 0
                    let minimum = min(length / 2, max(10, length / 4))
                    for offset in 0..<length {
                        let index = start + offset * stride
                        if matches(index) && (outward == 0 || !matches(index + outward, tolerance: 5)) {
                            run += 1
                            if run >= minimum { return true }
                        } else {
                            run = 0
                        }
                    }
                    return false
                }
                guard edge(top * width + left, 1, w, top < 2 ? 0 : -2 * width),
                      edge(bottom * width + left, 1, w, bottom >= height - 2 ? 0 : 2 * width),
                      edge(top * width + left, width, h, left < 2 ? 0 : -2),
                      edge(top * width + right, width, h, right >= width - 2 ? 0 : 2)
                else { continue }
                result.append(CGRect(x: CGFloat(left) * sx, y: CGFloat(top) * sy,
                                     width: CGFloat(w) * sx, height: CGFloat(h) * sy))
            }
        }
        return result
    }

    static func target(at point: CGPoint, in regions: [CGRect]) -> CGRect? {
        // Prefer a direct hit, then the closest edge. Never expand the resulting crop.
        var best: CGRect?
        var distance: CGFloat = 5
        for rect in regions {
            let d = hypot(max(rect.minX - point.x, point.x - rect.maxX, 0),
                          max(rect.minY - point.y, point.y - rect.maxY, 0))
            let bestArea = best.map { $0.width * $0.height } ?? .infinity
            if d < distance || (d == distance && rect.width * rect.height < bestArea) {
                best = rect
                distance = d
            }
        }
        return best
    }
}
