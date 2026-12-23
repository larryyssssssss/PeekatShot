import XCTest
import AppKit
import ImageIO
import UniformTypeIdentifiers
import SnapPinCore
@testable import SnapPin

final class ProjectPrivacyTests: XCTestCase {
    private let crop = CGRect(x: 4, y: 3, width: 45, height: 36)
    private func sample() throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 100, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0,y: 0,width: 100,height: 80))
        return try XCTUnwrap(ctx.makeImage())
    }

    @MainActor func testNoPrivateHistoryOrAIFiles() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url); CapturePrivacy.enabled = false }
        let history = HistoryManager(directory: url)
        let image = try sample()
        CapturePrivacy.enabled = true
        XCTAssertNil(history.record(cgImage: image, source: .ocr, ocrText: "sample"))
        CapturePrivacy.enabled = false
        let mark = AnnotationItem(tool: .highlighter, color: RGBAColor(r: 255, g: 204, b: 0),
                                  points: [CGPoint(x: 10, y: 20), CGPoint(x: 35, y: 20)])
        let copy = try XCTUnwrap(EditableCapture.render(source: image, crop: crop, scale: 2, items: [mark],
                                                        keepLiveAnnotations: true))
        let pinDraft = try XCTUnwrap(EditableCapture.draft(copy))
        XCTAssertEqual(pinDraft.items.map(\.id), [mark.id])
        XCTAssertTrue(CapturePrivacy.isPrivate(pinDraft.base))
        XCTAssertNil(history.record(cgImage: copy, source: .pin))
        let store = AIChatSessionStore(directory: url, ephemeral: true)
        let id = store.createNewSession().id
        let file = try XCTUnwrap(store.saveAttachment(cgImage: image))
        store.appendMessage(AIChatMessage(role: .user, text: "sample", imageFileName: file), to: id)
        XCTAssertNotNil(store.loadAttachmentBase64(fileName: file))
        store.deleteSession(id)
        XCTAssertNil(store.loadAttachmentBase64(fileName: file))
        history.flush()
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: url.path).isEmpty)
    }

    @MainActor func testProjectRestoreFlattenAndDelete() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let old = EditableCapture.enabled
        defer { EditableCapture.enabled = old; try? FileManager.default.removeItem(at: dir) }
        EditableCapture.enabled = true
        let history = HistoryManager(directory: dir)
        let color = RGBAColor(r: 5, g: 6, b: 7)
        let secret = AnnotationItem(tool: .text, color: color, startPoint: CGPoint(x: 10,y: 8), text: "secret")
        let mask = AnnotationItem(tool: .mosaic, color: color, startPoint: CGPoint(x: 5,y: 4), endPoint: CGPoint(x: 46,y: 30))
        let arrow = AnnotationItem(tool: .arrow, color: color, startPoint: CGPoint(x: 9,y: 8), endPoint: CGPoint(x: 22,y: 16))
        let source = try sample()
        let output = try XCTUnwrap(EditableCapture.render(source: source, crop: crop, scale: 2, items: [secret,mask,arrow]))
        let item = try XCTUnwrap(history.record(cgImage: output, source: .screenshot))
        XCTAssertEqual(history.project(for: item)?.items.count, 1)
        history.flush()
        let restored = HistoryManager(directory: dir)
        let draft = try XCTUnwrap(restored.project(for: item))
        XCTAssertEqual(draft.items.map(\.id), [arrow.id])
        XCTAssertEqual(draft.items.first?.startPoint, CGPoint(x: 10, y: 10))
        XCTAssertEqual(draft.base.width, 90)
        let center = try XCTUnwrap(draft.base.cropping(to: CGRect(x: 40,y: 30,width: 1,height: 1)))
        let pixel = NSBitmapImageRep(cgImage: center).colorAt(x: 0,y: 0)?.usingColorSpace(.deviceRGB)
        XCTAssertLessThan(try XCTUnwrap(pixel).redComponent, 0.99)
        restored.delete(item)
        restored.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: HistoryManager.projectURL(item.id, in: dir).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: history.imageURL(for: item).path))
    }

    @MainActor func testRotatedJPEGImportPreservesOriginal() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try sample(), [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let original = try Data(contentsOf: url)
        let image = try XCTUnwrap(ProjectEditor.decode(url))
        XCTAssertEqual(image.width, 80)
        XCTAssertEqual(image.height, 100)
        XCTAssertEqual(try Data(contentsOf: url), original)
    }
}

extension ProjectPrivacyTests {
    @MainActor func testCanvasKeysAndEditorCommit() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else { throw XCTSkip("Requires AppKit display") }
        let cg = try sample()
        let frame = CGRect(x: 0,y: 0,width: 100,height: 80)
        let capture = DisplayCapture(screen: screen, displayID: 42, screenFrame: frame,
            scaleFactor: 1, cgImage: cg, nsImage: NSImage(cgImage: cg, size: frame.size), pixelBuffer: nil)
        func key(_ text: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
              windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
        }
        let canvas = CaptureCanvasView(frame: frame, capture: capture, detector: WindowDetector(), mode: .standard)
        var quick: CGImage?
        canvas.onQuickOCR = { quick = $0 }
        canvas.keyDown(with: try key("a",0,.command))
        canvas.keyDown(with: try key("o",31,.shift))
        XCTAssertEqual(quick?.width,100)
        let next = CaptureCanvasView(frame: frame, capture: capture, detector: WindowDetector(), mode: .standard)
        var copied = false
        next.onComplete = { if case .copy = $0 { copied = true } }
        next.keyDown(with: try key("v",9))
        next.keyDown(with: try key("p",35))
        next.keyDown(with: try key("\r",36))
        XCTAssertTrue(copied)
        var committed: CGImage?
        let editor = PinAnnotationWindowController(cgImage: cg, anchorFrame: frame, standalone: true) { committed = $0 }
        let view = try XCTUnwrap(editor.window?.contentView)
        view.keyDown(with: try key("\r",36))
        XCTAssertEqual(committed?.height, 80)
    }
}
