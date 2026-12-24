import XCTest
import AppKit
import SnapPinCore
@testable import SnapPin

final class CollageAndPinRestoreTests: XCTestCase {
    private func image() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 12, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(context.makeImage())
    }

    private func snapshot(_ image: CGImage, x: CGFloat) -> ClosedPinSnapshot {
        let geometry = PinGeometry(size: CGSize(width: 160, height: 120), angle: .pi / 2)
        return ClosedPinSnapshot(cgImage: image, frame: geometry.windowFrame(center: CGPoint(x: x, y: 80)),
                                 geometry: geometry, opacity: 0.6)
    }

    @MainActor func testLastClosedFirstAndOldestEvicted() async throws {
        var stack = ClosedPinStack()
        let source = try image()
        for index in 0..<12 {
            stack.push(snapshot(source, x: CGFloat(index)))
        }
        XCTAssertEqual(stack.count, 10)
        for index in (2..<12).reversed() {
            let restored = try XCTUnwrap(stack.pop())
            XCTAssertTrue(restored.cgImage === source)
            XCTAssertEqual(restored.frame.midX, CGFloat(index), accuracy: 0.001)
            XCTAssertEqual(restored.geometry.angle, .pi / 2)
            XCTAssertEqual(restored.opacity, 0.6)
        }
        XCTAssertNil(stack.pop())
    }

    @MainActor func testPrivatePinDoesNotReplaceLastPublicPin() async throws {
        var stack = ClosedPinStack()
        let normal = try image()
        let hidden = try image()
        CapturePrivacy.mark(hidden)
        stack.push(snapshot(normal, x: 10))
        stack.push(snapshot(hidden, x: 20))
        XCTAssertEqual(stack.count, 1)
        XCTAssertTrue(stack.pop()?.cgImage === normal)
    }

    @MainActor func testClosedPinsKeepTheirOwnHistoryAssociation() async throws {
        var stack = ClosedPinStack()
        let source = try image()
        let id = UUID()
        var linked = snapshot(source, x: 10)
        linked.historyItemID = id
        stack.push(linked)
        stack.push(snapshot(source, x: 20))
        let temporary = try XCTUnwrap(stack.pop())
        XCTAssertNil(temporary.historyItemID)
        XCTAssertEqual(stack.pop()?.historyItemID, id)
    }

    @MainActor func testEmptyRestoreReturnsFalse() async {
        let manager = PinManager.shared
        manager.clearClosedPins()
        XCTAssertFalse(manager.canRestoreClosedPin)
        XCTAssertFalse(manager.restoreLastClosedPin())
        XCTAssertEqual(manager.closedPinCount, 0)
    }

    @MainActor func testCollageRecordsOnlySuccessfulPublicOutput() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let history = HistoryManager(directory: directory)
        defer {
            history.flush()
            try? FileManager.default.removeItem(at: directory)
        }
        let inputs = [try image(), try image()]
        func render() throws -> CGImage {
            try XCTUnwrap(Collage.render(inputs, horizontal: true, gap: 0, background: nil))
        }

        CollageController.finishExport(try render(), images: inputs, history: history) { _ in false }
        XCTAssertTrue(history.items.isEmpty)

        let output = try render()
        CollageController.finishExport(output, images: inputs, history: history) { delivered in
            XCTAssertTrue(delivered === output)
            XCTAssertTrue(history.items.isEmpty)
            return true
        }
        XCTAssertEqual(history.items.map(\.source), [.screenshot])

        CapturePrivacy.mark(inputs[1])
        let hidden = try render()
        CollageController.finishExport(hidden, images: inputs, history: history) { delivered in
            XCTAssertTrue(CapturePrivacy.isPrivate(delivered))
            return true
        }
        XCTAssertTrue(CapturePrivacy.isPrivate(hidden))
        XCTAssertEqual(history.items.count, 1)
        history.flush()
        let persisted = HistoryManager(directory: directory)
        XCTAssertEqual(persisted.items.map(\.id), history.items.map(\.id))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".png") }.count, 1)
    }
}
