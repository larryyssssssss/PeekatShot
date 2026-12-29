import XCTest
import CoreGraphics
import SnapPinCore

final class ScrollStitchTests: XCTestCase {
    private func viewport(_ offset: Int, bars: Bool = false) throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 64, height: 200, bitsPerComponent: 8, bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for y in 0..<200 {
            let n = y + offset
            let tone = bars && (y < 20 || y >= 180) ? 0 : ((n * n * 137 + 57 * n) % 997)
            ctx.setFillColor(gray: CGFloat(tone) / 997, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 199 - y, width: 64, height: 1))
        }
        return try XCTUnwrap(ctx.makeImage())
    }

    func testBothDirectionsAndFixedBars() throws {
        let a = try viewport(0, bars: true), b = try viewport(61, bars: true)
        guard case .joined(let down) = ImageStitcher.stitch(base: a, nextFrame: b),
              case .joined(let up) = ImageStitcher.stitch(base: b, nextFrame: a, direction: .up)
        else { return XCTFail("Missing odd shift") }
        XCTAssertEqual(down.image.height, 261)
        XCTAssertEqual(up.image.height, 261)
        XCTAssertEqual(up.image.dataProvider?.data as Data?, down.image.dataProvider?.data as Data?)
        guard case .joined(let three) = ImageStitcher.stitch(base: down.image, nextFrame: try viewport(132, bars: true), previous: b)
        else { return XCTFail("Third frame") }
        XCTAssertEqual(three.image.height, 332)
    }

    func testFailureReasons() throws {
        let a = try viewport(0)
        guard case .unchanged = ImageStitcher.stitch(base: a, nextFrame: a),
              case .unmatched = ImageStitcher.stitch(base: a, nextFrame: try viewport(400)),
              case .limit = ImageStitcher.stitch(base: a, nextFrame: try viewport(50), maxHeight: 240),
              case .invalidSize = ImageStitcher.stitch(base: a, nextFrame: try XCTUnwrap(a.cropping(to: CGRect(x: 0, y: 0, width: 12, height: 40))))
        else { return XCTFail("Unexpected classification") }
    }
}

extension ScrollStitchTests {
    func testLargeStepAndShortFinalStepPreserveAllRows() throws {
        let offsets = [0, 120, 164, 288, 293]
        let frames = try offsets.map { try viewport($0) }
        for direction in [ImageStitcher.Direction.down, .up] {
            let order = direction == .down ? Array(frames.indices) : Array(frames.indices.reversed())
            var result = frames[order[0]]
            for (i, j) in zip(order, order.dropFirst()) {
                guard case .joined(let joined) = ImageStitcher.stitch(
                    base: result, nextFrame: frames[j], previous: frames[i], direction: direction
                ) else { return XCTFail("Missed frame at offset \(offsets[j])") }
                XCTAssertEqual(joined.addedPixels, abs(offsets[j] - offsets[i]))
                result = joined.image
            }
            XCTAssertEqual(result.height, 493)
            for (i, frame) in frames.enumerated() {
                let region = try XCTUnwrap(result.cropping(to: CGRect(x: 0, y: offsets[i], width: 64, height: 200)))
                XCTAssertEqual(try pixels(region), try pixels(frame))
            }
        }
    }

    private func pixels(_ image: CGImage) throws -> Data {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 64, height: 200, bitsPerComponent: 8, bytesPerRow: 256,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 200))
        return Data(bytes: try XCTUnwrap(ctx.data), count: 256 * 200)
    }

    func testSparseCardsAndAmbiguousRepeatedRows() throws {
        func cards(_ offset: Int, repeated: Bool) throws -> CGImage {
            let ctx = try XCTUnwrap(CGContext(data: nil, width: 64, height: 200, bitsPerComponent: 8, bytesPerRow: 256,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 200))
            for y in stride(from: 0, to: 400, by: 33) {
                ctx.setFillColor(gray: repeated ? 0.3 : CGFloat(y % 73) / 100, alpha: 1)
                ctx.fill(CGRect(x: 10, y: 199 - y + offset, width: repeated ? 28 : 20 + y % 27, height: 4))
            }
            return try XCTUnwrap(ctx.makeImage())
        }
        guard case .joined(let joined) = ImageStitcher.stitch(base: try cards(0, repeated: false), nextFrame: try cards(118, repeated: false)),
              case .unmatched = ImageStitcher.stitch(base: try cards(0, repeated: true), nextFrame: try cards(22, repeated: true))
        else { return XCTFail("Require a unique visual match") }
        XCTAssertEqual(joined.addedPixels, 118)
    }
}
