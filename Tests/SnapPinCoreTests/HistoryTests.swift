import XCTest
import CoreGraphics
@testable import SnapPin

final class HistoryTests: XCTestCase {
    @MainActor func testOrderedHistoryWrites() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let history = HistoryManager(directory: dir)
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let first = try XCTUnwrap(history.record(cgImage: image, source: .ocr))
        XCTAssertNotNil(history.loadCGImage(for: first))
        history.updateOCRText("updated", for: first.id)
        let second = try XCTUnwrap(history.record(cgImage: image, source: .pin))
        history.delete(second)
        history.flush()
        let restored = HistoryManager(directory: dir)
        XCTAssertEqual(restored.items.map(\.id), [first.id])
        XCTAssertEqual(restored.items.first?.ocrText, "updated")
        XCTAssertEqual(restored.loadThumbnail(for: first, maxPixelSize: 16)?.size.width, 16)
        XCTAssertEqual(restored.loadThumbnail(for: first, maxPixelSize: 32)?.size.width, 32)
        XCTAssertFalse(FileManager.default.fileExists(atPath: history.imageURL(for: second).path))
        for _ in 0..<8 { history.record(cgImage: image, source: .screenshot) }
        history.clearAll()
        history.flush()
        XCTAssertTrue(HistoryManager(directory: dir).items.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".png") }.isEmpty)
    }
}
