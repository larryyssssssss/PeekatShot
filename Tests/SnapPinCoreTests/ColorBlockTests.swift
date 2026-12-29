import XCTest
import CoreGraphics
@testable import SnapPin

final class ColorBlockTests: XCTestCase {
    private let size = CGSize(width: 800, height: 600)
    private func sample(_ rects: [CGRect], scale: Int, dark: Bool) throws -> [CGRect] {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 800 * scale, height: 600 * scale,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        ctx.translateBy(x: 0, y: -600)
        ctx.setFillColor(gray: dark ? 0.08 : 1, alpha: 1)
        ctx.fill(CGRect(origin: .zero, size: size))
        for r in rects {
            ctx.setFillColor(gray: dark ? 0.16 : 0.95, alpha: 1)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: 18, cornerHeight: 18, transform: nil))
            ctx.fillPath()
        }
        // Disjoint glyph-like marks should not split a card or turn plain text into a card.
        ctx.setFillColor(gray: dark ? 1 : 0, alpha: 1)
        for y in [30, 116, 138, 210] {
            for x in stride(from: 255, to: 672, by: 11) {
                ctx.fill(CGRect(x: x, y: y, width: 7, height: 11))
            }
        }
        return ColorBlockDetector.detect(in: try XCTUnwrap(ctx.makeImage()), size: size)
    }

    func testLightAndDarkRoundedBubblesWithTextAndPadding() throws {
        let card = CGRect(x: 226, y: 100, width: 516, height: 65)
        let other = CGRect(x: 226, y: 194, width: 516, height: 46)
        for scale in [1, 2] {
            for dark in [true, false] {
                let blocks = try sample([card, other], scale: scale, dark: dark)
                XCTAssertEqual(blocks.count, 2)
                for point in [CGPoint(x: 260, y: 120), CGPoint(x: 712, y: 150), CGPoint(x: 222, y: 134)] {
                    let hit = try XCTUnwrap(ColorBlockDetector.target(at: point, in: blocks))
                    XCTAssertEqual(hit.minX, card.minX, accuracy: 1)
                    XCTAssertEqual(hit.maxX, card.maxX, accuracy: 1)
                    XCTAssertEqual(hit.minY, card.minY, accuracy: 1)
                    XCTAssertEqual(hit.maxY, card.maxY, accuracy: 1)
                }
                XCTAssertNil(ColorBlockDetector.target(at: CGPoint(x: 300, y: 181), in: blocks))
            }
        }
    }

    func testIgnorePlainParagraphsSmallControlsAndPageBackground() throws {
        XCTAssertTrue(try sample([CGRect(x: 12, y: 90, width: 94, height: 44),
                                  CGRect(x: 12, y: 170, width: 190, height: 26)], scale: 2, dark: false).isEmpty)
    }

    func testClosestEdgeAndFrontWindowBoundary() {
        let first = CGRect(x: 200, y: 100, width: 300, height: 60)
        let second = first.offsetBy(dx: 0, dy: 66)
        let point = CGPoint(x: 320, y: 164)
        XCTAssertEqual(ColorBlockDetector.target(at: point, in: [first, second]), second)
        let display = CGRect(x: -800, y: 0, width: 800, height: 600)
        let window = DetectedWindowInfo(windowID: 82, ownerPID: 1, ownerName: "Demo", title: "",
            quartzRect: CGRect(x: -510, y: 122, width: 80, height: 120), layer: 0)
        let detector = WindowDetector(windows: [window], primaryScreenHeight: 600)
        XCTAssertNil(detector.colorBlock(at: point, in: [second], screenFrame: display))
        let visible = WindowDetector(windows: [], primaryScreenHeight: 600)
        XCTAssertEqual(visible.colorBlock(at: point, in: [second], screenFrame: display)?.localRect, second)
    }
}
