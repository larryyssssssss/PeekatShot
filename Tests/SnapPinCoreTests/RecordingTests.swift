import XCTest
import ImageIO
@testable import SnapPin

final class RecordingTests: XCTestCase {
    func testLongGIFCoversFullRecording() {
        let timing = RegionRecorderController.gifTiming(seconds: 120, fps: 12)
        XCTAssertEqual(timing.count, 600)
        XCTAssertEqual(timing.delay * Double(timing.count), 120, accuracy: 0.001)
    }

    func testSafeReplacementAndRecovery() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("input.mp4")
        let target = dir.appendingPathComponent("old.mp4")
        let old = Data("old".utf8), new = Data("new".utf8)
        try old.write(to: target)
        try new.write(to: source)
        do {
            try await RegionRecorderController.exportRecording(source: source, destination: target, isGIF: true)
            XCTFail("Invalid video must not overwrite destination")
        } catch {
            XCTAssertEqual(try Data(contentsOf: target), old)
            XCTAssertEqual(try Data(contentsOf: source), new)
        }
        try await RegionRecorderController.exportRecording(source: source, destination: target, isGIF: false)
        XCTAssertEqual(try Data(contentsOf: target), new)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["old.mp4"])
    }
}
