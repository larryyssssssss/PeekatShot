import XCTest
import AppKit
import ImageIO
@testable import SnapPin

final class QuickDragTests: XCTestCase {
    @MainActor func testPendingAndPrivateDragsOfferOnePNGWithoutHistory() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        func promise(_ width: Int) throws -> ScreenshotPromise {
            let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: 100, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            return ScreenshotPromise(image: try XCTUnwrap(ctx.makeImage()))
        }
        let first = try promise(48)
        let second = try promise(77)
        let types = first.writableTypes(for: pasteboard)
        XCTAssertEqual(types.filter { $0 == .png }.count, 1)
        XCTAssertFalse(types.contains(.fileURL))
        let png = try XCTUnwrap(first.pasteboardPropertyList(forType: .png) as? Data)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
        let url = dir.appendingPathComponent("target.png")
        first.filePromiseProvider(first, writePromiseTo: url) { XCTAssertNil($0) }
        let saved = try Data(contentsOf: url)
        XCTAssertEqual(saved, png)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(saved as CFData, nil))
        XCTAssertEqual(CGImageSourceCreateImageAtIndex(source, 0, nil)?.width, 48)
        second.filePromiseProvider(second, writePromiseTo: url) { XCTAssertNotNil($0) }
        XCTAssertEqual(try Data(contentsOf: url), saved)
        XCTAssertNotEqual(first.filePromiseProvider(first, fileNameForType: first.fileType),
                          second.filePromiseProvider(second, fileNameForType: second.fileType))
    }
}
