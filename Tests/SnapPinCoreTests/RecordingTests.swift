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

extension RecordingTests {
    func testSyntheticVideoToGIF() async throws {
        let candidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
        guard let ffmpeg = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw XCTSkip("Optional FFmpeg integration test")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("input.mp4")
        let target = dir.appendingPathComponent("output.gif")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpeg)
        process.arguments = ["-loglevel", "error", "-f", "lavfi", "-i", "testsrc2=size=64x64:rate=12:duration=60",
                             "-c:v", "libx264", "-preset", "ultrafast", source.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        try await RegionRecorderController.exportRecording(source: source, destination: target, isGIF: true)
        let gif = try XCTUnwrap(CGImageSourceCreateWithURL(target as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(gif), 600)
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(gif, 599, nil) as? [String: Any])
        let timing = try XCTUnwrap(props[kCGImagePropertyGIFDictionary as String] as? [String: Any])
        let delay = try XCTUnwrap(timing[kCGImagePropertyGIFDelayTime as String] as? Double)
        XCTAssertEqual(delay * 600, 60, accuracy: 0.01)
    }
}
