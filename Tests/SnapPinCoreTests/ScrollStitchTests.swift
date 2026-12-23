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
