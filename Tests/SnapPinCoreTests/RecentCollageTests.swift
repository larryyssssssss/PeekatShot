import XCTest
import SnapPinCore
@testable import SnapPin

final class RecentCollageTests: XCTestCase {
    func testLayoutNativePixelsAndSafetyCaps() throws {
        let sizes = [CGSize(width: 3, height: 2), CGSize(width: 1, height: 4)]
        let v = try XCTUnwrap(Collage.layout(sizes, horizontal: false, gap: 2))
        XCTAssertEqual(v.size, CGSize(width: 3, height: 8))
        XCTAssertEqual(v.frames, [CGRect(x: 0, y: 6, width: 3, height: 2), CGRect(x: 1, y: 0, width: 1, height: 4)])
        let h = try XCTUnwrap(Collage.layout(sizes, horizontal: true, gap: 1))
        XCTAssertEqual(h.size, CGSize(width: 5, height: 4))
        XCTAssertEqual(h.frames[1].origin.x, 4)
        XCTAssertNil(Collage.layout([], horizontal: false, gap: 0))
        XCTAssertNil(Collage.layout([CGSize(width: 8000, height: 8000)], horizontal: true, gap: 0))
        XCTAssertNil(Collage.layout(sizes, horizontal: false, gap: -1))
    }

    func testOrderTransparencyAndBackground() throws {
        func tile(_ white: CGFloat) throws -> CGImage {
            let ctx = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.setFillColor(CGColor(gray: white, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
            return try XCTUnwrap(ctx.makeImage())
        }
        let images = try [tile(1), tile(0)]
        let output = try XCTUnwrap(Collage.render(images, horizontal: false, gap: 1, background: nil))
        let data = try XCTUnwrap(output.dataProvider?.data)
        let bytes = try XCTUnwrap(CFDataGetBytePtr(data))
        XCTAssertEqual(bytes[0], 255)
        XCTAssertEqual(bytes[output.bytesPerRow + 3], 0)
        XCTAssertEqual(bytes[2 * output.bytesPerRow], 0)
        let white = try XCTUnwrap(Collage.render(images, horizontal: true, gap: 1, background: CGColor(gray: 1, alpha: 1)))
        let data2 = try XCTUnwrap(white.dataProvider?.data)
        XCTAssertEqual(CFDataGetBytePtr(data2)[7], 255)
    }
}
