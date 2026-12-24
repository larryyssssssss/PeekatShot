import CoreGraphics
import XCTest
@testable import SnapPin

final class HistoryUpgradeTests: XCTestCase {
    private func image(_ width: Int = 8) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: 8, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(context.makeImage())
    }

    @MainActor func testLegacyMetadata() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let id = UUID()
        let json = """
        [{"id":"\(id.uuidString)","createdAt":42,"pixelWidth":8,"pixelHeight":8,
          "imageFileName":"SnapPin_old.png","source":"screenshot","ocrText":"原文"}]
        """
        try Data(json.utf8).write(to: dir.appendingPathComponent(".snappin_history.json"))
        XCTAssertTrue(HistoryManager.writePNG(cgImage: try image(), to: dir.appendingPathComponent("SnapPin_old.png")))
        let old = try XCTUnwrap(HistoryManager(directory: dir).items.first)
        XCTAssertEqual(old, HistoryItem(id: id, createdAt: Date(timeIntervalSinceReferenceDate: 42),
            pixelWidth: 8, pixelHeight: 8, imageFileName: "SnapPin_old.png", source: .screenshot, ocrText: "原文"))
        XCTAssertFalse(old.isFavorite)
        XCTAssertNil(old.sourceAppName)
        XCTAssertNil(old.sourceAppBundleID)
    }

    @MainActor func testFavoritePruningAndClearing() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var limit = 8
        let history = HistoryManager(directory: dir, historyLimit: { limit })
        defer { history.flush(); try? FileManager.default.removeItem(at: dir) }
        let screenshot = try image()
        let records = try (0..<8).map { _ in try XCTUnwrap(history.record(cgImage: screenshot, source: .screenshot)) }
        history.toggleFavorite(for: records[0].id)
        limit = 5
        history.pruneIfNeeded()
        XCTAssertEqual(history.items.map(\.id), [7, 6, 5, 4, 0].map { records[$0].id })
        history.clearAll()
        history.flush()
        let restored = HistoryManager(directory: dir)
        XCTAssertEqual(restored.items.map(\.id), [records[0].id])
        XCTAssertEqual(restored.items.first?.isFavorite, true)
        XCTAssertNotNil(restored.loadCGImage(for: records[0]))
        restored.clearAll(includeFavorites: true)
        restored.flush()
        XCTAssertTrue(restored.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: restored.imageURL(for: records[0]).path))
    }

    @MainActor func testFavoritesCanExceedLimitAndBeDeletedExplicitly() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var limit = 6
        let history = HistoryManager(directory: dir, historyLimit: { limit })
        defer { history.flush(); try? FileManager.default.removeItem(at: dir) }
        let screenshot = try image()
        for _ in 0..<6 {
            let item = try XCTUnwrap(history.record(cgImage: screenshot, source: .pin))
            history.setFavorite(true, for: item.id)
        }
        limit = 5
        history.pruneIfNeeded()
        history.record(cgImage: screenshot, source: .screenshot)
        XCTAssertEqual(history.items.count, 6)
        XCTAssertTrue(history.items.allSatisfy(\.isFavorite))
        history.delete(try XCTUnwrap(history.items.first))
        XCTAssertEqual(history.items.count, 5)
    }

    @MainActor func testSourceAppsAndSafeWriteBack() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let history = HistoryManager(directory: dir)
        defer { history.flush(); try? FileManager.default.removeItem(at: dir) }
        let screenshot = try image()
        for name in ["Safari", " ", "Finder", "Safari"] {
            history.record(cgImage: screenshot, source: .screenshot, sourceAppName: name, sourceAppBundleID: "test.app")
        }
        let id = try XCTUnwrap(history.items.first?.id)
        history.updateOCRText(" \n", for: id)
        history.updateAutoOCRText("  ", for: id)
        XCTAssertEqual(history.items.first?.ocrText, " \n")
        history.updateAutoOCRText(" 索引\n", for: id)
        XCTAssertEqual(history.items.first?.ocrText, "索引")
        history.updateOCRText("人工", for: id)
        history.updateAutoOCRText("迟到", for: id)
        history.flush()
        let restored = HistoryManager(directory: dir)
        XCTAssertEqual(restored.availableSourceApps(), ["Finder", "Safari"])
        XCTAssertEqual(restored.items.first?.sourceAppBundleID, "test.app")
        XCTAssertEqual(restored.items.first?.ocrText, "人工")
        history.clearAll()
        history.updateAutoOCRText("迟到", for: id)
        XCTAssertTrue(history.items.isEmpty)
    }

    @MainActor func testClearCancelsOnlyRemovedJobs() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let finished = expectation(description: "收藏项完成索引")
        var calls: [Int] = []
        weak var target: HistoryManager?
        let indexer = HistoryOCRIndexer(recognizer: { image in
            calls.append(image.width)
            return " 本地文字 "
        }, isEnabled: { true }, writeBack: { text, id in
            target?.updateAutoOCRText(text, for: id)
            finished.fulfill()
        })
        let history = HistoryManager(directory: dir, indexer: indexer, historyLimit: { 5 })
        target = history
        defer {
            indexer.cancelAll()
            history.flush()
            try? FileManager.default.removeItem(at: dir)
        }
        history.record(cgImage: try image(1), source: .screenshot)
        history.record(cgImage: try image(2), source: .screenshot)
        let manual = try XCTUnwrap(history.record(cgImage: try image(3), source: .ocr, ocrText: "人工"))
        history.setFavorite(true, for: manual.id)
        let saved = try XCTUnwrap(history.record(cgImage: try image(4), source: .screenshot))
        history.setFavorite(true, for: saved.id)
        history.clearAll()
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertEqual(calls, [4])
        XCTAssertEqual(history.items.compactMap(\.ocrText), ["本地文字", "人工"])
    }

    @MainActor func testSerialCancellationPrivacyAndDeduplication() async throws {
        let first = UUID(), removed = UUID(), next = UUID(), last = UUID()
        let started = expectation(description: "首项开始")
        let finished = expectation(description: "末项写回")
        var resume: CheckedContinuation<Void, Never>?
        var calls: [Int] = []
        var writes: [UUID] = []
        var busy = false
        let indexer = HistoryOCRIndexer(recognizer: { image in
            XCTAssertFalse(busy)
            busy = true
            defer { busy = false }
            calls.append(image.width)
            if image.width == 1 {
                await withCheckedContinuation { resume = $0; started.fulfill() }
            }
            return " result\n"
        }, isEnabled: { true }, writeBack: { text, id in
            XCTAssertEqual(text, "result")
            writes.append(id)
            if id == last { finished.fulfill() }
        })
        defer { indexer.cancelAll() }
        let hidden = try image(5)
        CapturePrivacy.mark(hidden)
        indexer.enqueue(id: UUID(), cgImage: hidden)
        indexer.enqueue(id: first, cgImage: try image(1))
        indexer.enqueue(id: first, cgImage: try image(6))
        indexer.enqueue(id: removed, cgImage: try image(2))
        indexer.enqueue(id: next, cgImage: try image(3))
        indexer.enqueue(id: next, cgImage: try image(7))
        indexer.enqueue(id: last, cgImage: try image(4))
        await fulfillment(of: [started], timeout: 2)
        indexer.cancel(id: removed)
        indexer.cancel(id: first)
        await Task.yield()
        XCTAssertEqual(calls, [1])
        resume?.resume()
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertEqual(calls, [1, 3, 4])
        XCTAssertEqual(writes, [next, last])
    }
}
