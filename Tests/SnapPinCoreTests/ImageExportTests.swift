import ImageIO
import SnapPinCore
import XCTest

final class ImageExportTests: XCTestCase {
    func testFixedDimensionsAndStrictLimitApplyTogether() throws {
        let source = try sample()
        let resized = try ImageExport.prepare(
            source, options: .init(size: .fixed(width: 240, height: 240, crop: true), format: .jpeg, maximumBytes: 12_000),
            jpegQuality: 0.95)
        let container = try XCTUnwrap(CGImageSourceCreateWithData(resized.data as CFData, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(container, 0, nil))
        XCTAssertEqual(decoded.width, 240)
        XCTAssertEqual(decoded.height, 240)
        XCTAssertLessThanOrEqual(resized.data.count, 12_000)
    }

    func testImpossibleFixedDimensionsFailAndOriginalModeMayShrink() throws {
        let source = try sample()
        XCTAssertThrowsError(try ImageExport.prepare(
            source, options: .init(size: .width(240), format: .png, maximumBytes: 10), jpegQuality: 0.95
        )) { error in
            guard case ImageExport.Failure.unachievableLimit = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }

        let resized = try ImageExport.prepare(
            source, options: .init(size: .original, format: .png, maximumBytes: 12_000), jpegQuality: 0.95)
        XCTAssertLessThan(resized.width, source.width)
        XCTAssertEqual(resized.height, Int((Double(resized.width) / 2).rounded()))
        XCTAssertLessThanOrEqual(resized.data.count, 12_000)
    }

    private func sample() throws -> CGImage {
        let width = 400
        let height = 200
        var random: UInt64 = 2718
        var pixels = Data(count: width * height * 4)
        pixels.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            for pixel in 0..<(width * height) {
                random = 2_862_933_555_777_941_757 &* random &+ 3_037_000_493
                bytes[pixel * 4] = UInt8(truncatingIfNeeded: random >> 23)
                bytes[pixel * 4 + 1] = UInt8(truncatingIfNeeded: random >> 34)
                bytes[pixel * 4 + 2] = UInt8(truncatingIfNeeded: random >> 45)
                bytes[pixel * 4 + 3] = 255
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: pixels as CFData))
        return try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
    }
}
